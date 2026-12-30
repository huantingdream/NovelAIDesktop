#!/usr/bin/env python3
"""Stage a locally built APK for the existing tag workflow. Never publish a release."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import ssl
import subprocess
import sys
import tempfile
import time
import zipfile

REPO = "huantingdream/NovelAIDesktop"
ROOT = Path(__file__).resolve().parents[1]
UNSIGNED = "app-release.apk"
SIGNED = "NovelAI-Studio-Android.apk"
CERT = "2a53f2b984aba5e803638b24fad38d30934ce6d52982c8967b417b8fe6295552"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def output(*args, stdin=None):
    return subprocess.check_output(args, cwd=ROOT, text=True, input=stdin).strip()


def gh(*args):
    return json.loads(output("gh", *args))


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def expected_digest(message):
    lines = message.splitlines()
    values = [s.partition(":")[2].strip() for s in lines if s.startswith("Local-APK-SHA256:")]
    require(len(values) == 1 and re.fullmatch("[a-f0-9]{64}", values[0])
            and not any(s.startswith("Release-Platforms:") for s in lines),
            "Expected exactly one Local-APK-SHA256 trailer and no Release-Platforms")
    return values[0]


def check_draft(release, tag, sha):
    require(release["isDraft"] is True and release["tagName"] == tag
            and release["targetCommitish"] == sha and type(release["databaseId"]) is int,
            "Expected a draft targeting the exact release commit")
    assets = {a["name"]: a for a in release["assets"]}
    require(len(assets) == len(release["assets"]), "Duplicate draft assets")
    return assets


def match(asset, path):
    require(asset["state"] == "uploaded" and asset["size"] == path.stat().st_size
            and asset["digest"] == "sha256:" + digest(path), f"Draft mismatch: {path.name}")


def same_payload(unsigned, signed):
    with zipfile.ZipFile(unsigned) as before, zipfile.ZipFile(signed) as after:
        for archive in (before, after):
            require(len(archive.namelist()) == len(set(archive.namelist())), "Duplicate APK paths")
        old, new = set(before.namelist()), set(after.namelist())
        require(old <= new and all(re.fullmatch(r"META-INF/[\w-]+\.(SF|MF|RSA|DSA|EC)", n)
                                   for n in new - old), "Unexpected APK file list")
        require(all(before.read(n) == after.read(n) for n in old), "APK contents changed")


def build_tools():
    sdk = os.getenv("ANDROID_HOME") or os.getenv("ANDROID_SDK_ROOT")
    folder = (Path(sdk) if sdk else Path.home() / "Library/Android/sdk") / "build-tools"
    versions = [p for p in folder.iterdir() if re.fullmatch(r"\d+\.\d+\.\d+", p.name)]
    require(versions, "Install Android SDK build-tools and check ANDROID_HOME")
    return max(versions, key=lambda p: tuple(map(int, p.name.split("."))))


def check_package(tools, apk, version, build):
    info = output(tools / "aapt2", "dump", "badging", apk)
    require(info.startswith(f"package: name='com.novelai.desktop.novel_ai_desktop' "
                            f"versionCode='{build}' versionName='{version}' ")
            and "native-code: 'arm64-v8a'" in info.splitlines(), "Wrong app, version or architecture")


def verify(tools, unsigned, signed):
    output(tools / "zipalign", "-c", "-P", "16", "4", signed)
    certs = output(tools / "apksigner", "verify", "--print-certs-pem", signed)
    pem = re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", certs, re.S)
    require(len(pem) == 1 and hashlib.sha256(ssl.PEM_cert_to_DER_cert(pem[0])).hexdigest() == CERT,
            "Unexpected Android signing certificate")
    same_payload(unsigned, signed)
    print(f"Verified certificate, alignment and package contents. SHA-256 {digest(signed)}")


def wait_for_build(tag, sha):
    for _ in range(36):
        runs = gh("run", "list", "--workflow", "ci.yml", "--event", "push", "--commit", sha,
                  "--json", "databaseId,headBranch,headSha")
        matches = [r for r in runs if r["headBranch"] == tag and r["headSha"] == sha]
        if matches:
            require(len(matches) == 1, "Ambiguous tag build")
            run = str(matches[0]["databaseId"])
            subprocess.run(["gh", "run", "watch", run, "--exit-status", "--interval", "24"],
                           cwd=ROOT, check=True)
            return run
        time.sleep(5)
    raise ValueError("No matching CI run. Check Actions before retrying.")


def submit(tag, unsigned, tools):
    sha = output("git", "rev-parse", "HEAD")
    require(not output("git", "status", "--porcelain"), "Commit the release changes first")
    origin = output("git", "remote", "get-url", "--push", "origin").removesuffix(".git")
    require(origin in ("https://github.com/" + REPO, "git@github.com:" + REPO), "Unexpected origin")
    trailers = output("git", "interpret-trailers", "--parse", stdin=output("git", "log", "-1", "--format=%B") + "\n")
    require(expected_digest(trailers) == digest(unsigned), "APK differs from the tagged commit")

    ref = "refs/tags/" + tag
    remote = output("git", "ls-remote", "origin", ref, ref + "^{}")
    if remote:
        require(remote.splitlines()[-1].split()[0] == sha, "Remote tag points elsewhere")
    else:
        require(gh("api", f"repos/{REPO}/git/ref/heads/main")["object"]["sha"] == sha,
                "Push this commit to main first")
        if output("git", "tag", "--list", tag):
            require(output("git", "rev-parse", ref + "^{commit}") == sha, "Local tag points elsewhere")
        releases = gh("release", "list", "--limit", "100", "--json", "tagName")
        if not any(r["tagName"] == tag for r in releases):
            output("gh", "release", "create", tag, "--draft", "--target", sha,
                   "--title", "NovelAI Desktop " + tag, "--notes", "")

    def draft():
        return gh("release", "view", tag, "--json", "databaseId,tagName,isDraft,targetCommitish,assets")

    initial = draft()
    assets = check_draft(initial, tag, sha)

    def refresh():
        current = draft()
        require(current["databaseId"] == initial["databaseId"], "Draft was replaced")
        return check_draft(current, tag, sha)

    if not remote:
        require(SIGNED not in assets, "Unexpected signed APK before tag creation")
        if UNSIGNED not in assets:
            output("gh", "release", "upload", tag, unsigned)
            assets = refresh()
        match(assets[UNSIGNED], unsigned)
        if not output("git", "tag", "--list", tag):
            output("git", "tag", "-a", tag, sha, "-m", "NovelAI Desktop " + tag)
        output("git", "push", "origin", ref + ":" + ref)
    run = wait_for_build(tag, sha)
    destination = ROOT / "dist-artifacts" / tag
    destination.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination) as staging:
        output("gh", "run", "download", run, "--name", "novelai-desktop-android", "--dir", staging)
        signed = Path(staging) / SIGNED
        verify(tools, unsigned, signed)
        target = destination / SIGNED
        if target.exists():
            require(digest(target) == digest(signed), f"Move the previous {target} first")
        else:
            os.link(signed, target)
        assets = refresh()
        if SIGNED not in assets:
            output("gh", "release", "upload", tag, signed)
            assets = refresh()
        match(assets[SIGNED], signed)
        if UNSIGNED in assets:
            match(assets[UNSIGNED], unsigned)
            api = assets[UNSIGNED]["apiUrl"]
            prefix = f"https://api.github.com/repos/{REPO}/releases/assets/"
            require(api.startswith(prefix) and api[len(prefix):].isdigit(), "Unexpected asset API URL")
            output("gh", "api", "-X", "DELETE", api)
        final = refresh()
        match(final[SIGNED], signed)
        require(UNSIGNED not in final, "Unsigned draft APK still present")
    print(f"Verified {target}. Draft updated. Add Windows and Apple files before publishing.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tag")
    parser.add_argument("--apk", type=Path, default=ROOT / "build/app/outputs/flutter-apk" / UNSIGNED)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--push-tag", action="store_true", help="Create draft, push tag and wait for CI")
    mode.add_argument("--verify-only", type=Path, metavar="SIGNED_APK", help="Offline checks only")
    args = parser.parse_args()
    declared = re.findall(r"^version: (\d+\.\d+\.\d+)\+(\d+)$",
                          (ROOT / "pubspec.yaml").read_text(), re.M)
    require(len(declared) == 1 and args.tag == "v" + declared[0][0], "Tag differs from pubspec.yaml")
    version, build = declared[0]
    app_const = re.findall(
        r"static const String appVersion = '(\d+\.\d+\.\d+)';",
        (ROOT / "lib/core/constants/app_constants.dart").read_text(),
    )
    require(
        len(app_const) == 1 and app_const[0] == version,
        "AppConstants.appVersion differs from pubspec.yaml",
    )
    unsigned = args.apk.resolve(strict=True)
    require(unsigned.name == UNSIGNED, f"Expected {UNSIGNED}")
    tools = build_tools()
    check_package(tools, unsigned, version, build)
    if args.verify_only:
        verify(tools, unsigned, args.verify_only.resolve(strict=True))
    else:
        os.environ["GH_REPO"] = REPO
        submit(args.tag, unsigned, tools)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError, zipfile.BadZipFile) as error:
        sys.exit(f"Android release stopped: {error}")
