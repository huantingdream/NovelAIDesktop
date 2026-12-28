#!/usr/bin/env python3
"""Inspect a stable iOS release. Only --publish writes to update-feeds."""

import argparse
import base64
import datetime
import hashlib
import io
import json
import os
import plistlib
import re
import struct
import sys
import urllib.error
import urllib.parse
import urllib.request
import zipfile

REPO = "huantingdream/NovelAIDesktop"
WEB = f"https://github.com/{REPO}"
RAW = f"https://raw.githubusercontent.com/{REPO}"
API = f"https://api.github.com/repos/{REPO}"
BRANCH = "update-feeds"
FILE = "sidestore.json"
SOURCE = f"{RAW}/{BRANCH}/{FILE}"
ASSET = "NovelAI-Studio-iOS-unsigned.ipa"
BUNDLE = "com.novelai.desktop.novelAiDesktop"
NAME = "NovelAI Studio"
APP = "Payload/Runner.app/"
MAX_IPA = 256 * 1024 * 1024
MAX_JSON = 2 * 1024 * 1024
NUMBER = r"(?:0|[1-9][0-9]{0,8})"
VERSION = re.compile(rf"{NUMBER}\.{NUMBER}\.{NUMBER}")


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def version_key(version):
    require(isinstance(version, str) and VERSION.fullmatch(version), "Invalid version")
    return tuple(map(int, version.split(".")))


def asset_url(version):
    return f"{WEB}/releases/download/v{version}/{ASSET}"


def icon_url(version):
    return (f"{RAW}/v{version}/ios/Runner/Assets.xcassets/"
            "AppIcon.appiconset/Icon-App-1024x1024%401x.png")


class GitHubRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        target = urllib.parse.urlsplit(newurl)
        require(req.get_method() == "GET" and not req.full_url.startswith(API)
                and target.scheme == "https" and target.netloc in {
                    "github.com", "release-assets.githubusercontent.com",
                    "objects.githubusercontent.com", "raw.githubusercontent.com",
                }, "Unexpected GitHub redirect")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def download(url, limit, *, method="GET", body=None):
    request = urllib.request.Request(url, data=body, method=method)
    request.add_header("User-Agent", "NovelAI-Desktop-SideStore")
    if url.startswith(API + "/"):
        request.add_header("Accept", "application/vnd.github+json")
        if body is not None:
            request.add_header("Content-Type", "application/json")
        if os.getenv("GITHUB_TOKEN"):
            request.add_unredirected_header("Authorization", "Bearer " + os.environ["GITHUB_TOKEN"])
    with urllib.request.build_opener(GitHubRedirect).open(request, timeout=60) as response:
        data = response.read(limit + 1)
    require(len(data) <= limit, "Oversized GitHub response")
    return data


def api(path, method="GET", **fields):
    body = json.dumps(fields).encode() if fields else None
    return json.loads(download(API + path, MAX_JSON, method=method, body=body))


def release_version(tag):
    require(isinstance(tag, str) and tag.startswith("v"), "Expected vX.Y.Z")
    version = tag[1:]
    version_key(version)
    release = api(f"/releases/tags/{tag}")
    require(release.get("tag_name") == tag and release.get("draft") is False
            and release.get("prerelease") is False
            and release.get("html_url") == f"{WEB}/releases/tag/{tag}",
            "Expected a published stable release from the official repository")
    assets = release["assets"]
    require(isinstance(assets, list), "Invalid release assets")
    matches = [a for a in assets if a["name"] == ASSET]
    if not matches:
        return None  # Windows/Android-only releases leave the iOS feed alone.
    require(len(matches) == 1, "Ambiguous IPA")
    asset = matches[0]
    digest = asset.get("digest") or ""
    date = release["published_at"]
    require(asset.get("state") == "uploaded" and asset.get("browser_download_url") == asset_url(version)
            and type(asset.get("size")) is int and 0 < asset["size"] <= MAX_IPA
            and re.fullmatch(r"sha256:[0-9a-f]{64}", digest), "Invalid IPA release metadata")
    datetime.datetime.strptime(date, "%Y-%m-%dT%H:%M:%SZ")
    return {"version": version, "date": date, "downloadURL": asset_url(version),
            "size": asset["size"], "sha256": digest[7:]}


def unsigned_runner(data):
    # Flutter frameworks may have ad-hoc signatures. The Runner itself must
    # be an unsigned iOS arm64 executable with no embedded entitlements.
    magic, cpu, _, kind, count, size, _, _ = struct.unpack_from("<8I", data)
    end = 32 + size
    require((magic, cpu, kind) == (0xFEEDFACF, 0x0100000C, 2)
            and 0 < count <= size // 8 and end <= len(data), "Expected an arm64 Runner")
    offset = 32
    for _ in range(count):
        command, length = struct.unpack_from("<II", data, offset)
        require(length >= 8 and offset + length <= end, "Invalid Mach-O command")
        require(command != 0x1D, "Runner contains a code signature")
        offset += length
    require(offset == end, "Invalid Mach-O header")


def inspect_ipa(data, version):
    require(len(data) == version["size"] and hashlib.sha256(data).hexdigest() == version["sha256"],
            "IPA size or SHA-256 mismatch")
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        names = archive.namelist()
        require(len(set(names)) == len(names) and sum(i.file_size for i in archive.infolist()) <= 4 * MAX_IPA,
                "Duplicate paths or oversized IPA")
        for name in names:
            require((name == "Payload/" or name.startswith(APP))
                    and "\\" not in name and ".." not in name.split("/")
                    and not name.lower().endswith(".mobileprovision")
                    and not name.startswith(APP + "_CodeSignature/")
                    and ".appex/" not in name and ".app/" not in name[len(APP):],
                    "Unexpected app, profile, extension or signature in IPA")
        require(archive.getinfo(APP + "Info.plist").file_size <= MAX_JSON
                and archive.getinfo(APP + "Runner").file_size <= MAX_IPA, "Unexpected bundle size")
        info = plistlib.loads(archive.read(APP + "Info.plist"))
        unsigned_runner(archive.read(APP + "Runner"))
    require(info.get("CFBundleIdentifier") == BUNDLE and info.get("CFBundleDisplayName") == NAME
            and info.get("CFBundleShortVersionString") == version["version"]
            and info.get("CFBundleExecutable") == "Runner" and info.get("CFBundlePackageType") == "APPL"
            and info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"]
            and re.fullmatch(NUMBER, info.get("CFBundleVersion", "")), "Unexpected iOS app or version")
    minimum = info["MinimumOSVersion"]
    require(re.fullmatch(r"[0-9]+\.[0-9]+(?:\.[0-9]+)?", minimum), "Invalid minimum iOS version")
    privacy = {k: v for k, v in info.items() if "UsageDescription" in k}
    require(all(isinstance(v, str) and v.strip() for v in privacy.values()), "Invalid usage description")
    return minimum, privacy, info["CFBundleVersion"]


def make_source(version, privacy):
    icon = icon_url(version["version"])
    # SideStore and AltStore Classic use IPA versions without PAL's
    # marketplaceID and buildVersion. Keep the exact case of the iOS ID.
    return {
        "name": NAME, "identifier": "com.huantingdream.novelaidesktop.source",
        "sourceURL": SOURCE, "iconURL": icon, "website": WEB,
        "apps": [{
            "name": NAME, "bundleIdentifier": BUNDLE, "developerName": "huantingdream",
            "localizedDescription": "使用 NovelAI 创作图片、编写故事和管理提示词。需自备相关服务账号。",
            "iconURL": icon, "versions": [version],
            # Legacy SideStore readers use the app-level fields.
            "version": version["version"], "versionDate": version["date"],
            "downloadURL": version["downloadURL"], "size": version["size"],
            "appPermissions": {"entitlements": [], "privacy": privacy},
        }],
        "news": [],
    }


def inspect_release(tag):
    version = release_version(tag)
    if version is None:
        return None
    minimum, privacy, build = inspect_ipa(download(version["downloadURL"], version["size"]), version)
    pubspec = download(f"{RAW}/{tag}/pubspec.yaml", MAX_JSON).decode()
    declared = re.findall(r"^version:[ \t]+([^\s]+)[ \t]*$", pubspec, re.MULTILINE)
    require(declared == [version["version"] + "+" + build], "IPA build differs from tagged pubspec")
    version["minOSVersion"] = minimum
    icon = download(icon_url(version["version"]), 4 * 1024 * 1024)
    require(icon.startswith(b"\x89PNG\r\n\x1a\n") and struct.unpack_from(">II", icon, 16) == (1024, 1024),
            "Missing 1024px iOS app icon at this tag")
    return make_source(version, privacy)


def merge(previous, candidate):
    if previous is None:
        return candidate
    require(previous.get("sourceURL") == SOURCE and previous.get("identifier") == candidate["identifier"]
            and len(previous["apps"]) == 1 and previous["apps"][0].get("bundleIdentifier") == BUNDLE,
            "Refusing to replace an unrelated source")
    old = previous["apps"][0]["versions"]
    require(isinstance(old, list) and old, "Invalid existing versions")
    keys = [version_key(v["version"]) for v in old]
    require(keys == sorted(set(keys), reverse=True), "Invalid existing version order")
    for item in old:
        require(item["downloadURL"] == asset_url(item["version"])
                and re.fullmatch("[a-f0-9]{64}", item["sha256"]), "Untrusted existing IPA")
    app = candidate["apps"][0]
    new = app["versions"][0]
    key = version_key(new["version"])
    if key in keys:
        require(new == old[keys.index(key)], "Refusing to replace an already published version")
        return None
    if key < keys[0]:
        return None
    return {**candidate, "apps": [{**app, "versions": [new, *old]}]}


def read_branch():
    try:
        head = api(f"/git/ref/heads/{BRANCH}")["object"]["sha"]
    except urllib.error.HTTPError as error:
        if error.code != 404:
            raise
        error.close()
        return None, None, None
    tree = api(f"/git/commits/{head}")["tree"]["sha"]
    root = api(f"/git/trees/{tree}")
    require(root["truncated"] is False, "Incomplete update-feeds tree")
    for entry in root["tree"]:
        if entry["path"] == FILE:
            require(entry["mode"] == "100644" and entry["type"] == "blob", "Unexpected feed file type")
            blob = api("/git/blobs/" + entry["sha"])
            require(blob["encoding"] == "base64", "Unexpected feed encoding")
            previous = json.loads(base64.b64decode(blob["content"]))
            require(isinstance(previous, dict), "Malformed feed")
            return head, tree, previous
    return head, tree, None


def publish(candidate):
    # Recheck the release in case its public asset changed between jobs.
    item = candidate["apps"][0]["versions"][0]
    tag = "v" + item["version"]
    current = release_version(tag)
    require(current and item == {**current, "minOSVersion": item["minOSVersion"]}
            and candidate == make_source(item, candidate["apps"][0]["appPermissions"]["privacy"]),
            "Release changed after verification")
    head, tree, previous = read_branch()
    source = merge(previous, candidate)
    if source is None:
        print("Feed already current or newer.")
        return
    # No worktree checkout of update-feeds. Keep the existing tree, then
    # publish one commit via a non-forced ref update or atomic ref creation.
    content = json.dumps(source, ensure_ascii=False, indent=2) + "\n"
    patch = {"tree": [{"path": FILE, "mode": "100644", "type": "blob", "content": content}]}
    if tree:
        patch["base_tree"] = tree
    updated = api("/git/trees", "POST", **patch)["sha"]
    commit = api("/git/commits", "POST", message=f"SideStore {tag}", tree=updated,
                 parents=[head] if head else [])["sha"]
    if head:
        api(f"/git/refs/heads/{BRANCH}", "PATCH", sha=commit, force=False)
    else:
        api("/git/refs", "POST", ref=f"refs/heads/{BRANCH}", sha=commit)
    print(f"Published {tag} at {SOURCE}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tag", nargs="?")
    parser.add_argument("--publish", action="store_true", help="Publish using GITHUB_TOKEN")
    args = parser.parse_args()
    if args.publish:
        require(os.getenv("GITHUB_TOKEN"), "Publishing requires GITHUB_TOKEN")
        if os.getenv("GITHUB_ACTIONS") == "true":
            require(not args.tag and os.getenv("GITHUB_REPOSITORY") == REPO,
                    "Expected verified output from the official Actions workflow")
            publish(json.loads(os.environ["VERIFIED_SOURCE"]))
            return
    # Local backfills must verify the complete public release themselves.
    source = inspect_release(args.tag)
    if source is None:
        print("No public unsigned IPA. Existing source unchanged.", file=sys.stderr)
    elif args.publish:
        publish(source)
    else:
        print(json.dumps(source, separators=(",", ":")))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, TypeError, OSError, zipfile.BadZipFile, struct.error) as error:
        sys.exit(f"SideStore verification failed: {error}")
