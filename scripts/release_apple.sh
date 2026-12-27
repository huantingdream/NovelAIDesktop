#!/usr/bin/env bash
set -euo pipefail

# Build & package macOS (arm64 DMG/ZIP/PKG) and iOS (arm64 unsigned IPA)
# locally on an Apple Silicon Mac, then optionally upload them to the
# GitHub Release draft created by CI and publish atomically once all 7
# release assets are present.
#
# Usage:
#   ./scripts/release_apple.sh v1.2.11 [--build-only]

TAG="${1:-}"
MODE="${2:-publish}"

if [[ -z "$TAG" || ! "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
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

echo "==> Building macOS release (arm64)"
flutter config --enable-macos-arm64-only
flutter build macos --release

CONTENTS="build/macos/Build/Products/Release/novel_ai_desktop.app/Contents"
for binary in "$CONTENTS/MacOS/novel_ai_desktop" "$CONTENTS/Frameworks/App.framework/App"; do
  archs="$(lipo -archs "$binary")"
  echo "    $binary: $archs"
  test "$archs" = "arm64"
done

echo "==> Packaging macOS DMG, ZIP & PKG"
mkdir -p "$STAGING/dmg-staging"
cp -R build/macos/Build/Products/Release/novel_ai_desktop.app "$STAGING/dmg-staging/NovelAI Desktop.app"
ln -s /Applications "$STAGING/dmg-staging/Applications"
hdiutil create -volname "NovelAI Desktop" \
  -srcfolder "$STAGING/dmg-staging" \
  -ov -format UDZO \
  "$OUT_DIR/NovelAI-Desktop-macOS.dmg"
ditto -c -k --keepParent "$STAGING/dmg-staging/NovelAI Desktop.app" "$OUT_DIR/NovelAI-Desktop-macOS.zip"
pkgbuild --component "$STAGING/dmg-staging/NovelAI Desktop.app" \
  --install-location /Applications "$OUT_DIR/NovelAI-Desktop-macOS.pkg"

echo "==> Building iOS release (arm64 unsigned IPA)"
flutter build ios --release --no-codesign
IOS_ARCHS="$(lipo -archs build/ios/iphoneos/Runner.app/Runner)"
echo "    iOS Runner: $IOS_ARCHS"
test "$IOS_ARCHS" = "arm64"
mkdir -p "$STAGING/ios-ipa-staging/Payload"
cp -R build/ios/iphoneos/Runner.app "$STAGING/ios-ipa-staging/Payload/Runner.app"
(cd "$STAGING/ios-ipa-staging" && zip -qr "$OUT_DIR/NovelAI-Studio-iOS-unsigned.ipa" Payload)

MAX_BYTES=$((256 * 1024 * 1024))
APPLE_ASSETS=(
  "NovelAI-Desktop-macOS.dmg"
  "NovelAI-Desktop-macOS.zip"
  "NovelAI-Desktop-macOS.pkg"
  "NovelAI-Studio-iOS-unsigned.ipa"
)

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
    cp -f "$OUT_DIR/$name" "dist-artifacts/$name"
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
  if ASSET_NAMES="$(gh release view "$TAG" --json assets --jq '.assets[].name' 2>/dev/null)"; then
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

echo "==> Uploading 4 local Apple artifacts to $TAG"
gh release upload "$TAG" \
  "$OUT_DIR/NovelAI-Desktop-macOS.dmg" \
  "$OUT_DIR/NovelAI-Desktop-macOS.zip" \
  "$OUT_DIR/NovelAI-Desktop-macOS.pkg" \
  "$OUT_DIR/NovelAI-Studio-iOS-unsigned.ipa" \
  --clobber

echo "==> Verifying all 7 release assets exist"
FINAL_ASSETS="$(gh release view "$TAG" --json assets --jq '.assets[].name')"
for asset in "${CI_ASSETS[@]}" "${APPLE_ASSETS[@]}"; do
  if ! printf '%s\n' "$FINAL_ASSETS" | grep -Fxq "$asset"; then
    echo "Error: Missing asset $asset on release $TAG" >&2
    exit 1
  fi
done

echo "==> Publishing $TAG as latest release"
gh release edit "$TAG" --draft=false --latest
echo "==> Release $TAG published successfully!"
