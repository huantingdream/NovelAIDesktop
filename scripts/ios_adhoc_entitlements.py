"""Generate or check the single Runner target's Ad Hoc signing entitlements."""

import argparse
import datetime
import hashlib
import os
import plistlib
from pathlib import Path


def require(condition, message):
    if not condition:
        raise SystemExit(f"Invalid iOS signing configuration: {message}")


def expected_entitlements(profile, bundle_id, team, fingerprint):
    expiration = profile.get("ExpirationDate")
    require(
        isinstance(expiration, datetime.datetime)
        and expiration.replace(tzinfo=datetime.timezone.utc)
        > datetime.datetime.now(datetime.timezone.utc),
        "expired or missing provisioning profile expiration date",
    )
    allowed = profile.get("Entitlements", {})
    require(
        "iOS" in profile.get("Platform", [])
        and profile.get("ProvisionedDevices")
        and not profile.get("ProvisionsAllDevices")
        and allowed.get("get-task-allow") is False,
        "an iOS Ad Hoc distribution profile for registered devices is required",
    )
    require(
        team in profile.get("TeamIdentifier", [])
        and team == allowed.get("com.apple.developer.team-identifier"),
        "wrong team",
    )
    # Match the certificate identifier displayed by security find-identity.
    require(
        any(
            hashlib.sha1(cert).hexdigest().upper() == fingerprint
            for cert in profile.get("DeveloperCertificates", [])
        ),
        "the distribution identity is not included in the profile",
    )
    app_id = allowed.get("application-identifier", "")
    prefix = app_id.partition(".")[0]
    require(
        prefix in profile.get("ApplicationIdentifierPrefix", [])
        and app_id == f"{prefix}.{bundle_id}",
        "use an explicit App ID matching Runner's bundle identifier",
    )
    groups = allowed.get("keychain-access-groups", [])
    require(
        app_id in groups or f"{prefix}.*" in groups,
        "profile does not permit Runner's keychain group",
    )
    return {
        "application-identifier": app_id,
        "com.apple.developer.team-identifier": team,
        "keychain-access-groups": [app_id],
        "get-task-allow": False,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile", type=Path)
    parser.add_argument("info", type=Path)
    parser.add_argument("entitlements", type=Path)
    parser.add_argument("--verify", action="store_true")
    args = parser.parse_args()
    expected = expected_entitlements(
        plistlib.loads(args.profile.read_bytes()),
        plistlib.loads(args.info.read_bytes())["CFBundleIdentifier"],
        os.environ["NOVELAI_IOS_TEAM_ID"],
        os.environ["NOVELAI_IOS_SIGN_IDENTITY"],
    )
    if args.verify:
        require(
            plistlib.loads(args.entitlements.read_bytes()) == expected,
            "signed entitlements do not match the provisioning configuration",
        )
    else:
        args.entitlements.write_bytes(plistlib.dumps(expected))


if __name__ == "__main__":
    main()
