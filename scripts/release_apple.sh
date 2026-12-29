#!/usr/bin/env bash
set -euo pipefail

# Build & package macOS (arm64 DMG/ZIP/PKG) and iOS (arm64 unsigned IPA)
# locally on an Apple Silicon Mac, then optionally upload them to the
# GitHub Release draft created by CI after verifying 7 packages and appcast.xml.
#
# Usage:
#   ./scripts/release_apple.sh v1.2.11 [--build-only]
# Optional signing, notarization and private iOS Ad Hoc export:
#   docs/apple-signing.md. Configured Mac builds contact Apple even in
#   --build-only mode. The Ad Hoc IPA is never a public release asset.

TAG="${1:-}"
MODE="${2-publish}"

if [[ $# -gt 2 || -z "$TAG" || ! "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Usage: $0 <vX.Y.Z> [--build-only]" >&2
  exit 1
fi

if [[ "$MODE" != "publish" && "$MODE" != "--build-only" ]]; then
  echo "Unknown option: $MODE (expected --build-only)" >&2
  exit 1
fi

if [[ "$(uname -m)" != "arm64" ]]; then
  echo "Error: Apple Silicon (arm64) Mac is required." >&2
  exit 1
fi

EXPECTED_VER="${TAG#v}"
PUBSPEC_VER="$(sed -nE 's/^version:[[:space:]]*([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' pubspec.yaml | head -n1)"
APP_CONST_VER="$(sed -nE "s/.*appVersion[[:space:]]*=[[:space:]]*'([0-9]+\.[0-9]+\.[0-9]+)'.*/\1/p" lib/core/constants/app_constants.dart | head -n1)"

if [[ "$PUBSPEC_VER" != "$EXPECTED_VER" || "$APP_CONST_VER" != "$EXPECTED_VER" ]]; then
  echo "Error: Version mismatch. tag=$EXPECTED_VER pubspec=$PUBSPEC_VER app_constants=$APP_CONST_VER" >&2
  exit 1
fi

# shellcheck source=scripts/apple_signing.sh
source "$(dirname "$0")/apple_signing.sh"
validate_signing_options

if [[ "$MODE" == "publish" ]]; then
  gh auth status >/dev/null
  if ! git diff --quiet || ! git diff --cached --quiet; then
    echo "Error: Tracked working tree has uncommitted changes." >&2
    exit 1
  fi
  HEAD_SHA="$(git rev-parse HEAD)"
  TAG_SHA="$(git rev-parse "${TAG}^{commit}" 2>/dev/null || true)"
  if [[ -z "$TAG_SHA" || "$HEAD_SHA" != "$TAG_SHA" ]]; then
    echo "Error: HEAD ($HEAD_SHA) must match tag $TAG ($TAG_SHA)." >&2
    exit 1
  fi
fi

STAGING="$(mktemp -d "${TMPDIR:-/tmp}/novelai-apple-release.XXXXXXXX")"
trap 'rm -rf "$STAGING"' EXIT

OUT_DIR="$STAGING/dist-artifacts"
mkdir -p "$OUT_DIR"

echo "==> Installing Flutter dependencies"
flutter pub get

DART_DEFINES=()
if [[ -n "${GOOGLE_DRIVE_CLIENT_ID:-}" ]]; then
  DART_DEFINES+=("--dart-define=GOOGLE_DRIVE_CLIENT_ID=${GOOGLE_DRIVE_CLIENT_ID}")
fi
if [[ -n "${GOOGLE_DRIVE_CLIENT_SECRET:-}" ]]; then
  DART_DEFINES+=("--dart-define=GOOGLE_DRIVE_CLIENT_SECRET=${GOOGLE_DRIVE_CLIENT_SECRET}")
fi

echo "==> Building macOS release (arm64)"
flutter config --enable-macos-arm64-only
flutter build macos --release ${DART_DEFINES[@]+"${DART_DEFINES[@]}"}

CONTENTS="build/macos/Build/Products/Release/novel_ai_desktop.app/Contents"
for binary in "$CONTENTS/MacOS/novel_ai_desktop" "$CONTENTS/Frameworks/App.framework/App"; do
  archs="$(lipo -archs "$binary")"
  echo "    $binary: $archs"
  test "$archs" = "arm64"
done

echo "==> Packaging macOS DMG, ZIP & PKG"
mkdir -p "$STAGING/dmg-staging"
MAC_APP="$STAGING/dmg-staging/NovelAI Desktop.app"
DMG="$OUT_DIR/NovelAI-Desktop-macOS.dmg"
ZIP_FILE="$OUT_DIR/NovelAI-Desktop-macOS.zip"
PKG="$OUT_DIR/NovelAI-Desktop-macOS.pkg"
ditto "${CONTENTS%/Contents}" "$MAC_APP"
if [[ "$SIGN_MAC" == 1 ]]; then
  sign_and_notarize_app
fi
ln -s /Applications "$STAGING/dmg-staging/Applications"
hdiutil create -volname "NovelAI Desktop" \
  -srcfolder "$STAGING/dmg-staging" \
  -ov -format UDZO \
  "$DMG"
ditto -c -k --keepParent "$MAC_APP" "$ZIP_FILE"
if [[ "$SIGN_MAC" == 1 ]]; then
  sign_and_verify_packages
else
  pkgbuild --component "$MAC_APP" --install-location /Applications "$PKG"
fi
hdiutil verify "$DMG"
unzip -tq "$ZIP_FILE"

echo "==> Verifying Sparkle installation and signing the final archive and feed"
ditto -x -k "$ZIP_FILE" "$STAGING/sparkle-check"
SPARKLE_APP="$STAGING/sparkle-check/NovelAI Desktop.app"
codesign --verify --deep --strict "$SPARKLE_APP"
SPARKLE_TOOLS="build/macos/SourcePackages/artifacts/sparkle/Sparkle/bin"
python3 -B scripts/sparkle_feed.py "$TAG" "$SPARKLE_APP" "$ZIP_FILE" "$SPARKLE_TOOLS"

echo "==> Building iOS release (arm64 unsigned IPA)"
flutter build ios --release --no-codesign ${DART_DEFINES[@]+"${DART_DEFINES[@]}"}
IOS_ARCHS="$(lipo -archs build/ios/iphoneos/Runner.app/Runner)"
echo "    iOS Runner: $IOS_ARCHS"
test "$IOS_ARCHS" = "arm64"
mkdir -p "$STAGING/ios-ipa-staging/Payload"
IOS_APP="$STAGING/ios-ipa-staging/Payload/Runner.app"
ditto build/ios/iphoneos/Runner.app "$IOS_APP"
profiles="$(find "$IOS_APP" -iname '*.mobileprovision' -print)"
if [[ -n "$profiles" ]]; then
  fail "Unexpected private profile in unsigned app. Clean the iOS build and retry."
fi
(cd "$STAGING/ios-ipa-staging" && zip -qry "$OUT_DIR/NovelAI-Studio-iOS-unsigned.ipa" Payload)
unzip -tq "$OUT_DIR/NovelAI-Studio-iOS-unsigned.ipa"

MAX_BYTES=$((256 * 1024 * 1024))
APPLE_ASSETS=(
  "NovelAI-Desktop-macOS.dmg"
  "NovelAI-Desktop-macOS.zip"
  "NovelAI-Desktop-macOS.pkg"
  "NovelAI-Studio-iOS-unsigned.ipa"
  "appcast.xml"
)
if [[ "$SIGN_IOS" == 1 ]]; then
  echo "==> Creating a local-only iOS Ad Hoc IPA"
  sign_and_verify_ios
  APPLE_ASSETS+=("NovelAI-Studio-iOS-signed.ipa")
fi

echo "==> Verifying Apple artifacts"
for name in "${APPLE_ASSETS[@]}"; do
  file="$OUT_DIR/$name"
  size="$(stat -f%z "$file")"
  if [[ "$size" -le 0 || "$size" -gt "$MAX_BYTES" ]]; then
    echo "Error: $name has invalid size: $size bytes" >&2
    exit 1
  fi
  shasum -a 256 "$file"
done

if [[ "$MODE" == "--build-only" ]]; then
  mkdir -p dist-artifacts
  for name in "${APPLE_ASSETS[@]}"; do
    if [[ "$name" == "NovelAI-Studio-iOS-signed.ipa" ]]; then
      install -m 600 "$OUT_DIR/$name" "dist-artifacts/$name"
    else
      cp -f "$OUT_DIR/$name" "dist-artifacts/$name"
    fi
  done
  echo "==> Done (--build-only). Artifacts copied to dist-artifacts/"
  exit 0
fi

CI_ASSETS=(
  "NovelAI-Desktop-Windows-Setup.exe"
  "NovelAI-Desktop-Windows-Portable.zip"
  "NovelAI-Studio-Android.apk"
)

echo "==> Waiting for CI draft release $TAG with Windows + Android assets..."
for attempt in $(seq 1 60); do
  if ASSET_NAMES="$(gh release view "$TAG" --json isDraft,assets --jq 'if .isDraft then .assets[].name else "PUBLISHED" end' 2>/dev/null)"; then
    [[ "$ASSET_NAMES" != "PUBLISHED" ]] || fail "$TAG is already public. Refusing to overwrite assets."
    missing=0
    for asset in "${CI_ASSETS[@]}"; do
      if ! printf '%s\n' "$ASSET_NAMES" | grep -Fxq "$asset"; then
        missing=1
      fi
    done
    if [[ "$missing" -eq 0 ]]; then
      echo "    CI draft release ready."
      break
    fi
  fi
  if [[ "$attempt" -eq 60 ]]; then
    echo "Error: Timed out waiting for CI draft release $TAG." >&2
    exit 1
  fi
  sleep 15
done

echo "==> Uploading 4 local Apple packages and signed appcast to $TAG"
gh release upload "$TAG" \
  "$OUT_DIR/NovelAI-Desktop-macOS.dmg" \
  "$OUT_DIR/NovelAI-Desktop-macOS.zip" \
  "$OUT_DIR/NovelAI-Desktop-macOS.pkg" \
  "$OUT_DIR/NovelAI-Studio-iOS-unsigned.ipa" \
  "$OUT_DIR/appcast.xml" \
  --clobber

echo "==> Verifying all 7 packages and the signed feed"
FINAL_ASSETS="$(gh release view "$TAG" --json isDraft,assets --jq 'select(.isDraft) | .assets[].name')"
if grep -Exq 'NovelAI-Studio-iOS-signed\.ipa|app-release\.apk' <<< "$FINAL_ASSETS"; then
  fail "A private IPA or unsigned APK is present in the draft. Remove it before publishing."
fi
for asset in "${CI_ASSETS[@]}" "${APPLE_ASSETS[@]}"; do
  if ! printf '%s\n' "$FINAL_ASSETS" | grep -Fxq "$asset"; then
    echo "Error: Missing asset $asset on release $TAG" >&2
    exit 1
  fi
done
for asset in "${APPLE_ASSETS[@]}"; do
  remote="$(gh release view "$TAG" --json assets --jq ".assets[] | select(.name == \"$asset\" and .state == \"uploaded\") | .digest")"
  [[ "$remote" == "sha256:$(shasum -a 256 "$OUT_DIR/$asset" | cut -d ' ' -f 1)" ]] ||
    fail "Release digest mismatch for $asset"
done

echo "==> Publishing $TAG as latest release"
gh release edit "$TAG" --draft=false --latest
echo "==> Release $TAG published successfully!"
