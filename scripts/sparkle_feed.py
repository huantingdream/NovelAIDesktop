"""Sign the final macOS ZIP and its release-specific Sparkle 2 appcast."""

import base64
from pathlib import Path
import plistlib
import re
import subprocess
import sys
from xml.etree import ElementTree as ET

BUNDLE = "com.huantingdream.novelAiDesktop"
ACCOUNT = BUNDLE + ".sparkle"
RELEASES = "https://github.com/huantingdream/NovelAIDesktop/releases"
ARCHIVE = "NovelAI-Desktop-macOS.zip"
NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", NS)


def check_app(info, tag, key, declared):
    if (not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag)
            or info["CFBundleIdentifier"] != BUNDLE
            or info["CFBundleShortVersionString"] != tag[1:]
            or not re.fullmatch(r"[1-9][0-9]*", info["CFBundleVersion"])
            or declared != tag[1:] + "+" + info["CFBundleVersion"]):
        raise ValueError("The ZIP must match the release tag, build number and existing bundle ID")
    if (info["SUPublicEDKey"] != key or len(base64.b64decode(key, validate=True)) != 32
            or not all(info.get(k) is True for k in (
                "SURequireSignedFeed", "SURequireFeedBundleIdentifier",
                "SUVerifyUpdateBeforeExtraction", "SUEnableInstallerLauncherService"))):
        raise ValueError("Check Sparkle security settings and the project signing key in Keychain")


def appcast(info, tag, size, signature):
    if not 0 < size <= 256 * 1024 ** 2 or len(base64.b64decode(signature, validate=True)) != 64:
        raise ValueError("Invalid ZIP size or EdDSA signature")
    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "NovelAI Desktop"
    ET.SubElement(channel, f"{{{NS}}}bundleIdentifier").text = BUNDLE
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = "NovelAI Desktop " + tag
    ET.SubElement(item, "link").text = f"{RELEASES}/tag/{tag}"
    for field, key in [("version", "CFBundleVersion"), ("shortVersionString", "CFBundleShortVersionString"),
                       ("minimumSystemVersion", "LSMinimumSystemVersion")]:
        ET.SubElement(item, f"{{{NS}}}{field}").text = info[key]
    ET.SubElement(item, "enclosure", {
        "url": f"{RELEASES}/download/{tag}/{ARCHIVE}",
        "length": str(size), "type": "application/octet-stream",
        f"{{{NS}}}edSignature": signature,
    })
    return ET.tostring(rss, encoding="utf-8", xml_declaration=True)


def sign(tag, app, archive, tools):
    if archive.name != ARCHIVE:
        raise ValueError("Unexpected release asset name")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    helper = app / "Contents/Frameworks/Sparkle.framework/Versions/Current"
    for component in ("Autoupdate", "Updater.app", "XPCServices/Installer.xpc"):
        if not (helper / component).exists():
            raise ValueError(f"Missing Sparkle helper in ZIP: {component}")
    key = subprocess.check_output([tools / "generate_keys", "--account", ACCOUNT, "-p"], text=True).strip()
    declared, = re.findall(r"^version:[ \t]+(\S+)$", Path("pubspec.yaml").read_text(), re.M)
    check_app(info, tag, key, declared)
    signer = [tools / "sign_update", "--account", ACCOUNT]
    signature = subprocess.check_output([*signer, "-p", archive], text=True).strip()
    subprocess.run([*signer, "--verify", archive, signature], check=True)
    feed = archive.with_name("appcast.xml")
    feed.write_bytes(appcast(info, tag, archive.stat().st_size, signature))
    subprocess.run([*signer, feed], check=True)
    subprocess.run([*signer, "--verify", feed], check=True)


if __name__ == "__main__":
    sign(sys.argv[1], *map(Path, sys.argv[2:]))
