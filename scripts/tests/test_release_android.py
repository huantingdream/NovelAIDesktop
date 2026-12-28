"""Offline checks for the handoff between a local Android build and signing."""

import tempfile
import unittest
import warnings
import zipfile
from pathlib import Path

from scripts import release_android as a


TAG = "v1.3.6"
COMMIT = "a" * 40
DIGEST = "b7" * 32
TRAILER = "Local-APK-SHA256: " + DIGEST


class ReleaseChecks(unittest.TestCase):
    def test_failed_checks_raise_even_when_assertions_are_disabled(self):
        a.require(True, "should pass")
        with self.assertRaises(ValueError):
            a.require(False, "should stop")

    def test_only_the_draft_at_the_requested_tag_and_commit(self):
        asset = {"name": "app-release.apk", "state": "uploaded",
                 "digest": "sha256:" + DIGEST, "size": 1024}
        draft = {"databaseId": 8, "tagName": TAG, "isDraft": True,
                 "targetCommitish": COMMIT, "assets": [asset]}
        self.assertEqual(a.check_draft(draft, TAG, COMMIT), {asset["name"]: asset})
        for change in (
            {"isDraft": False},
            {"tagName": "v1.3.5"},
            {"targetCommitish": "main"},
            {"targetCommitish": "c" * 40},
            {"assets": [asset, dict(asset, size=2048)]},
        ):
            with self.subTest(change=change), self.assertRaises(ValueError):
                a.check_draft({**draft, **change}, TAG, COMMIT)

    def test_exactly_one_digest_and_no_other_release_mode(self):
        self.assertEqual(a.expected_digest("Reviewed-by: QA\n" + TRAILER + "\n"), DIGEST)
        for message in (
            "",
            "Other-Local-APK-SHA256: " + DIGEST,
            TRAILER + "\n" + TRAILER,
            TRAILER + "\nLocal-APK-SHA256: invalid",
            TRAILER + "\nRelease-Platforms: windows,android",
            "Local-APK-SHA256: " + DIGEST.upper(),
            TRAILER[:-1],
            TRAILER + "0",
            TRAILER[:-1] + "z",
        ):
            with self.subTest(message=message), self.assertRaises(ValueError):
                a.expected_digest(message)


class PayloadChecks(unittest.TestCase):
    files = [
        ("AndroidManifest.xml", b"manifest"),
        ("classes.dex", b"dex"),
        ("lib/arm64-v8a/libapp.so", b"arm64"),
        ("META-INF/services/handler", b"service"),
    ]

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.unsigned = Path(folder.name) / "unsigned.apk"
        self.signed = Path(folder.name) / "signed.apk"
        self.write(self.unsigned, self.files)

    @staticmethod
    def write(path, entries, compression=zipfile.ZIP_STORED):
        with zipfile.ZipFile(path, "w", compression=compression) as archive:
            for name, data in entries:
                archive.writestr(name, data)

    def test_reordered_and_recompressed_with_only_signing_records_added(self):
        signatures = [("META-INF/" + name, b"signature") for name in (
            "MANIFEST.MF", "CERT.SF", "CERT.RSA", "CERT.DSA", "CERT.EC")]
        self.write(self.signed, self.files[::-1] + signatures, zipfile.ZIP_DEFLATED)
        a.same_payload(self.unsigned, self.signed)

    def test_changed_missing_or_extra_payload_is_rejected(self):
        for entries in (
            self.files[:-1],
            self.files[:-1] + [("META-INF/services/handler", b"changed")],
            self.files[:1] + [("classes.dex", b"DEX")] + self.files[2:],
            self.files + [("classes2.dex", b"dex")],
            self.files + [("assets/CERT.RSA", b"data")],
            self.files + [("META-INF/nested/CERT.SF", b"data")],
            self.files + [("META-INF/CERT.SF.bin", b"data")],
        ):
            self.write(self.signed, entries)
            with self.subTest(entries=entries), self.assertRaises(ValueError):
                a.same_payload(self.unsigned, self.signed)

    def test_duplicate_names_on_either_side_are_rejected(self):
        for path in (self.unsigned, self.signed):
            self.write(self.unsigned, self.files)
            self.write(self.signed, self.files)
            with warnings.catch_warnings():
                warnings.filterwarnings("ignore", message="Duplicate name:")
                self.write(path, self.files + [self.files[1]])
            with self.subTest(path=path), self.assertRaises(ValueError):
                a.same_payload(self.unsigned, self.signed)


if __name__ == "__main__":
    unittest.main()
