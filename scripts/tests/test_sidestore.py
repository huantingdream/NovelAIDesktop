"""Offline release inspection and GitHub publication tests."""

import base64
import hashlib
import io
import json
import plistlib
import struct
import unittest
import urllib.error
import urllib.request
import zipfile
from unittest.mock import patch

from scripts import sidestore as feed


PRIVACY = {
    "NSPhotoLibraryUsageDescription": "读取图片",
    "NSPhotoLibraryAddUsageDescription": "保存图片",
}
ICON = b"\x89PNG\r\n\x1a\n" + struct.pack(">I4sII", 13, b"IHDR", 1024, 1024)


def ipa(*, command=0x19, cpu=0x100000C, extra=None, **overrides):
    plist = {
        "CFBundleIdentifier": feed.BUNDLE,
        "CFBundleDisplayName": feed.NAME,
        "CFBundleShortVersionString": "1.3.5",
        "CFBundleVersion": "26",
        "CFBundleExecutable": "Runner",
        "CFBundlePackageType": "APPL",
        "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "MinimumOSVersion": "16.0",
        **PRIVACY,
        **overrides,
    }
    body = io.BytesIO()
    with zipfile.ZipFile(body, "w") as archive:
        archive.writestr(feed.APP + "Info.plist", plistlib.dumps(plist, fmt=plistlib.FMT_BINARY))
        archive.writestr(feed.APP + "Runner",
                         struct.pack("<10I", 0xFEEDFACF, cpu, 0, 2, 1, 8, 0, 0, command, 8))
        archive.writestr(feed.APP + "Frameworks/App.framework/_CodeSignature/CodeResources", b"")
        if extra:
            archive.writestr(extra, b"")
    return body.getvalue()


def release(data):
    return {
        "tag_name": "v1.3.5", "draft": False, "prerelease": False,
        "html_url": feed.WEB + "/releases/tag/v1.3.5",
        "published_at": "2026-12-28T04:10:53Z",
        "assets": [{"name": feed.ASSET, "state": "uploaded", "size": len(data),
                    "browser_download_url": feed.asset_url("1.3.5"),
                    "digest": "sha256:" + hashlib.sha256(data).hexdigest()}],
    }


def source(version="1.3.5"):
    return feed.make_source({
        "version": version, "date": "2026-12-28T04:10:53Z", "minOSVersion": "16.0",
        "size": 1234, "sha256": "a" * 64, "downloadURL": feed.asset_url(version),
    }, PRIVACY)


class InspectionTests(unittest.TestCase):
    def inspect(self, data, metadata=None, icon=ICON):
        files = {feed.asset_url("1.3.5"): data, feed.icon_url("1.3.5"): icon,
                 feed.RAW + "/v1.3.5/pubspec.yaml": b"version: 1.3.5+26\n"}
        with patch.object(feed, "api", return_value=metadata or release(data)), \
                patch.object(feed, "download", side_effect=lambda url, limit: files[url]):
            return feed.inspect_release("v1.3.5")

    def test_classic_permissions_and_public_metadata(self):
        data = ipa()
        result = self.inspect(data)
        self.assertEqual(result["sourceURL"],
                         "https://raw.githubusercontent.com/huantingdream/NovelAIDesktop/update-feeds/sidestore.json")
        app, = result["apps"]
        self.assertEqual(app["name"], "NovelAI Studio")
        self.assertEqual(app["bundleIdentifier"], "com.novelai.desktop.novelAiDesktop")
        self.assertNotIn("marketplaceID", app)
        self.assertEqual(app["appPermissions"], {"entitlements": [], "privacy": PRIVACY})
        version, = app["versions"]
        self.assertNotIn("buildVersion", version)
        self.assertEqual(version["size"], len(data))
        self.assertEqual(version["version"], "1.3.5")
        self.assertEqual(version["minOSVersion"], "16.0")
        self.assertEqual(version["sha256"], hashlib.sha256(data).hexdigest())
        for field in ("version", "downloadURL", "size"):
            self.assertEqual(app[field], version[field])
        self.assertEqual(app["versionDate"], "2026-12-28T04:10:53Z")
        self.assertEqual(app["versionDate"], version["date"])

    def test_local_backfill_verifies_the_tag_and_ignores_actions_payloads(self):
        with patch.dict(feed.os.environ, {"GITHUB_TOKEN": "mock", "VERIFIED_SOURCE": "{}"}, clear=True), \
                patch.object(feed, "inspect_release", return_value=source()) as inspect, \
                patch.object(feed, "publish") as publish, \
                patch("sys.argv", ["sidestore.py", "--publish", "v1.3.5"]):
            feed.main()
            inspect.assert_called_once_with("v1.3.5")
            publish.assert_called_once_with(source())

    def test_no_implicit_publish_and_no_actions_write_from_a_fork(self):
        with patch.dict(feed.os.environ, {}, clear=True), patch.object(feed, "publish") as publish:
            with patch("sys.argv", ["sidestore.py", "--publish", "v1.3.5"]), self.assertRaises(ValueError):
                feed.main()
            feed.os.environ.update(GITHUB_TOKEN="mock", GITHUB_ACTIONS="true", GITHUB_REPOSITORY="other/fork")
            with patch("sys.argv", ["sidestore.py", "--publish"]), self.assertRaises(ValueError):
                feed.main()
            publish.assert_not_called()

    def test_only_stable_official_tags(self):
        with patch.object(feed, "api") as api:
            for tag in ["main", "v1.2.3-beta", "v01.2.3", "v1.2.3\n", "v1.2.3/../../other", "--publish"]:
                with self.assertRaises(ValueError):
                    feed.inspect_release(tag)
            api.assert_not_called()
        for change in [{"prerelease": True}, {"draft": True}, {"tag_name": "v1.3.4"},
                       {"html_url": "https://example.invalid/other"}, {"published_at": ""}]:
            with self.assertRaises(ValueError):
                self.inspect(b"", {**release(b""), **change})

    def test_rejects_replaced_missing_or_ambiguous_metadata(self):
        data = ipa()
        for change in [{"state": "new"}, {"size": len(data) - 1}, {"size": feed.MAX_IPA + 1},
                       {"digest": None}, {"digest": "sha256:" + "0" * 64},
                       {"browser_download_url": "https://example.invalid/app.ipa"}]:
            metadata = release(data)
            metadata["assets"][0].update(change)
            with self.assertRaises(ValueError):
                self.inspect(data, metadata)
        metadata = release(data)
        metadata["assets"] *= 2
        with self.assertRaises(ValueError):
            self.inspect(data, metadata)

    def test_no_ipa_skips_without_downloading_anything(self):
        for name in ["NovelAI-Studio-Android.apk", "NovelAI-Studio-iOS-signed.ipa"]:
            with patch.object(feed, "api", return_value={**release(b""), "assets": [{"name": name}]}), \
                    patch.object(feed, "download") as fetch:
                self.assertIsNone(feed.inspect_release("v1.3.5"))
                fetch.assert_not_called()

    def test_bad_or_private_ipa_and_bad_icon(self):
        for options in [
            {"command": 0x1D}, {"cpu": 0x1000007}, {"CFBundleIdentifier": feed.BUNDLE.lower()},
            {"CFBundleShortVersionString": "1.3.4"}, {"CFBundleVersion": "25"},
            {"CFBundleSupportedPlatforms": ["iPhoneSimulator"]}, {"MinimumOSVersion": "unknown"},
            {"NSCameraUsageDescription": ""}, {"extra": feed.APP + "embedded.mobileprovision"},
            {"extra": feed.APP + "_CodeSignature/CodeResources"}, {"extra": "Payload/Other.app/Info.plist"},
            {"extra": feed.APP + "PlugIns/X.appex/Info.plist"},
        ]:
            with self.subTest(options=options), self.assertRaises(ValueError):
                self.inspect(ipa(**options))
        with self.assertRaises(ValueError):
            self.inspect(ipa(), icon=b"HTML")
        with self.assertRaises(zipfile.BadZipFile):
            self.inspect(b"invalid")

    def test_redirects_never_forward_api_requests_or_use_other_hosts(self):
        for original, target in [
            (feed.API + "/releases", "https://github.com/"),
            (feed.WEB, "https://github.com.example.invalid/"),
            (feed.WEB, "http://github.com/"),
        ]:
            with self.assertRaises(ValueError):
                feed.GitHubRedirect().redirect_request(
                    urllib.request.Request(original), None, 302, "", {}, target)


class PublicationTests(unittest.TestCase):
    def test_no_duplicates_downgrades_or_replacement(self):
        old = source("1.3.9")
        updated = feed.merge(old, source("1.3.10"))
        self.assertEqual([v["version"] for v in updated["apps"][0]["versions"]], ["1.3.10", "1.3.9"])
        self.assertIsNone(feed.merge(updated, source("1.3.8")))
        self.assertIsNone(feed.merge(updated, source("1.3.10")))
        replaced = source("1.3.10")
        replaced["apps"][0]["versions"][0]["sha256"] = "b" * 64
        with self.assertRaises(ValueError):
            feed.merge(updated, replaced)
        with self.assertRaises(ValueError):
            feed.merge({**old, "sourceURL": "other"}, source("1.3.10"))

    def publish(self, existing=False, race=False):
        data = source()
        latest = dict(data["apps"][0]["versions"][0])
        latest.pop("minOSVersion")
        writes = []
        old = base64.b64encode(json.dumps(source("1.3.4")).encode()).decode()

        def api(path, method="GET", **kwargs):
            if method == "GET":
                if not existing:
                    raise urllib.error.HTTPError(path, 404, "not found", {}, io.BytesIO())
                return {
                    "/git/ref/heads/update-feeds": {"object": {"sha": "old-head"}},
                    "/git/commits/old-head": {"tree": {"sha": "old-tree"}},
                    "/git/trees/old-tree": {"truncated": False, "tree": [
                        {"path": "another.json"},
                        {"path": feed.FILE, "mode": "100644", "type": "blob", "sha": "old-feed"},
                    ]},
                    "/git/blobs/old-feed": {"encoding": "base64", "content": old},
                }[path]
            writes.append((path, method, kwargs))
            if race and path.startswith("/git/refs"):
                raise urllib.error.HTTPError(path, 422, "not fast forward", {}, io.BytesIO())
            return {"sha": "next-" + path.split("/")[-1]}

        with patch.object(feed, "api", side_effect=api), patch.object(feed, "release_version", return_value=latest):
            if race:
                with self.assertRaises(urllib.error.HTTPError) as conflict:
                    feed.publish(data)
                conflict.exception.close()
            else:
                with patch("builtins.print"):
                    feed.publish(data)
        self.assertEqual(len(writes), 3)
        patch_tree, commit, ref = writes
        self.assertEqual(patch_tree[:2], ("/git/trees", "POST"))
        self.assertEqual(patch_tree[2].get("base_tree"), "old-tree" if existing else None)
        entry, = patch_tree[2]["tree"]
        self.assertEqual(entry["path"], "sidestore.json")
        self.assertEqual(len(json.loads(entry["content"])["apps"][0]["versions"]), 2 if existing else 1)
        self.assertEqual(commit[2]["parents"], ["old-head"] if existing else [])
        if existing:
            self.assertEqual(ref, ("/git/refs/heads/update-feeds", "PATCH", {"sha": "next-commits", "force": False}))
        else:
            self.assertEqual(ref, ("/git/refs", "POST", {"sha": "next-commits", "ref": "refs/heads/update-feeds"}))

    def test_orphan_bootstrap_and_non_forced_updates_preserve_other_files(self):
        for existing in [True, False]:
            for race in [True, False]:
                with self.subTest(existing=existing, race=race):
                    self.publish(existing, race)

    def test_replaced_release_stops_before_touching_branch(self):
        with patch.object(feed, "release_version", return_value=None), patch.object(feed, "api") as api:
            with self.assertRaises(ValueError):
                feed.publish(source())
            api.assert_not_called()


if __name__ == "__main__":
    unittest.main()
