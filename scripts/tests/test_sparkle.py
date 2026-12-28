import base64
from pathlib import Path
import plistlib
import sys
import unittest
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import sparkle_feed as feed


class SparkleFeedTest(unittest.TestCase):
    def setUp(self):
        self.info = plistlib.loads((ROOT / "macos/Runner/Info.plist").read_bytes())
        self.info.update(CFBundleIdentifier="com.huantingdream.novelAiDesktop",
                         CFBundleShortVersionString="1.3.6", CFBundleVersion="27",
                         LSMinimumSystemVersion="12.0")
        self.key = self.info["SUPublicEDKey"]
        self.signature = base64.b64encode(bytes(64)).decode("ascii")

    def test_signed_feed_contract(self):
        feed.check_app(self.info, "v1.3.6", self.key, "1.3.6+27")
        xml = ET.fromstring(feed.appcast(self.info, "v1.3.6", 42, self.signature))
        ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
        self.assertEqual(xml.findtext("channel/" + ns + "bundleIdentifier"),
                         "com.huantingdream.novelAiDesktop")
        item, = xml.findall("channel/item")
        self.assertEqual(item.findtext(ns+"version"), "27")
        self.assertEqual(item.findtext(ns+"shortVersionString"), "1.3.6")
        self.assertEqual(item.findtext(ns+"minimumSystemVersion"), "12.0")
        enclosure = item.find("enclosure")
        self.assertEqual(enclosure.get("url"), "https://github.com/huantingdream/NovelAIDesktop/"
                         "releases/download/v1.3.6/NovelAI-Desktop-macOS.zip")
        self.assertEqual(enclosure.get("length"), "42")
        self.assertEqual(enclosure.get(ns+"edSignature"), self.signature)

    def test_no_extra_background_installer_or_download_service(self):
        for key in ("SUEnableAutomaticChecks", "SUAllowsAutomaticUpdates", "SUAllowsPackageUpdates"):
            self.assertIs(self.info[key], False)
        self.assertEqual(self.info["SUSignedFeedFailureExpirationInterval"], 0)
        for cfg in ("Release", "DebugProfile"):
            permissions = plistlib.loads((ROOT / f"macos/Runner/{cfg}.entitlements").read_bytes())
            self.assertTrue(permissions["com.apple.security.app-sandbox"])
            self.assertEqual(permissions["com.apple.security.temporary-exception.mach-lookup.global-name"],
                             ["$(PRODUCT_BUNDLE_IDENTIFIER)-spks", "$(PRODUCT_BUNDLE_IDENTIFIER)-spki"])

    def test_reject_wrong_identity_build_key_and_unsigned_metadata(self):
        for values in (dict(CFBundleIdentifier="another.app"), dict(CFBundleVersion="26"),
                       dict(SUPublicEDKey=base64.b64encode(bytes(32)).decode("ascii")),
                       dict(SUEnableInstallerLauncherService=False), dict(SURequireSignedFeed=False),
                       dict(SURequireFeedBundleIdentifier=False), dict(SUVerifyUpdateBeforeExtraction=False)):
            with self.subTest(values=values), self.assertRaises(ValueError):
                feed.check_app({**self.info, **values}, "v1.3.6", self.key, "1.3.6+27")
        with self.assertRaises(ValueError):
            feed.check_app(self.info, "v1.3.7", self.key, "1.3.6+27")
        with self.assertRaises(ValueError):
            feed.appcast(self.info, "v1.3.6", 64, "")
        with self.assertRaises(ValueError):
            feed.appcast(self.info, "v1.3.6", 0, self.signature)
