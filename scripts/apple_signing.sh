#!/usr/bin/env bash
# Sourced by release_apple.sh. Keep this compatible with the system Bash 3.2.

fail() {
  echo "Error: $*" >&2
  exit 1
}

validate_signing_options() {
  SIGN_MAC=0
  SIGN_IOS=0
  # A variable explicitly set to an empty value is a configuration error.
  if [[ -n "${NOVELAI_MAC_APP_IDENTITY+x}${NOVELAI_MAC_INSTALLER_IDENTITY+x}${NOVELAI_MAC_NOTARY_PROFILE+x}" ]]; then
    [[ -n "${NOVELAI_MAC_APP_IDENTITY:-}" && -n "${NOVELAI_MAC_INSTALLER_IDENTITY:-}" &&
       -n "${NOVELAI_MAC_NOTARY_PROFILE:-}" ]] ||
      fail "Set all three NOVELAI_MAC_* signing variables, or unset all three."
    local team_pattern='\(([A-Z0-9]{10})\)$'
    [[ "$NOVELAI_MAC_APP_IDENTITY" == 'Developer ID Application: '* &&
       "$NOVELAI_MAC_APP_IDENTITY" =~ $team_pattern ]] ||
      fail "Expected the full Developer ID Application identity including Team ID."
    MAC_TEAM="${BASH_REMATCH[1]}"
    [[ "$NOVELAI_MAC_INSTALLER_IDENTITY" == 'Developer ID Installer: '*"($MAC_TEAM)" ]] ||
      fail "Expected the full Developer ID Installer identity for the same team."
    [[ "$(security find-identity -v -p codesigning)" == *\""$NOVELAI_MAC_APP_IDENTITY"\"* ]] ||
      fail "The Developer ID Application signing identity is unavailable."
    [[ "$(security find-identity -v -p basic)" == *\""$NOVELAI_MAC_INSTALLER_IDENTITY"\"* ]] ||
      fail "The Developer ID Installer signing identity is unavailable."
    xcrun --find notarytool >/dev/null
    xcrun --find stapler >/dev/null
    SIGN_MAC=1
  fi
  if [[ -n "${NOVELAI_IOS_TEAM_ID+x}${NOVELAI_IOS_SIGN_IDENTITY+x}${NOVELAI_IOS_PROFILE+x}" ]]; then
    [[ "$MODE" == "--build-only" ]] ||
      fail "Private iOS Ad Hoc signing is only supported with --build-only."
    [[ "${NOVELAI_IOS_TEAM_ID:-}" =~ ^[A-Z0-9]{10}$ &&
       "${NOVELAI_IOS_SIGN_IDENTITY:-}" =~ ^[A-F0-9]{40}$ &&
       -f "${NOVELAI_IOS_PROFILE:-}" ]] ||
      fail "Set iOS Team ID, Apple Distribution certificate fingerprint and Ad Hoc profile path together."
    [[ "$(security find-identity -v -p codesigning)" == *"$NOVELAI_IOS_SIGN_IDENTITY \"Apple Distribution: "* ]] ||
      fail "The Apple Distribution signing identity is unavailable."
    SIGN_IOS=1
  fi
  if [[ "$SIGN_MAC" == 0 ]]; then
    echo "==> No Developer ID configured. macOS packages will not be notarized."
  else
    echo "==> Developer ID enabled. Will submit the app, DMG and PKG to Apple for notarization."
  fi
}

# The runner embeds Flutter and plugin frameworks. Sign their inner code
# first. Never apply the runner's entitlements to frameworks or dylibs.
sign_frameworks() {
  local directory="$1" component
  shift
  find "$directory" -depth \( -type f -name '*.dylib' -o -type d -name '*.framework' \) \
    -print0 > "$STAGING/frameworks.list"
  while IFS= read -r -d '' component; do
    codesign --force "$@" "$component"
  done < "$STAGING/frameworks.list"
}

notarize() {
  local submission="$1" target="$2" receipt="$STAGING/notary.plist"
  echo "==> Notarizing $(basename "$target") with Apple"
  xcrun notarytool submit "$submission" --keychain-profile "$NOVELAI_MAC_NOTARY_PROFILE" \
    --wait --output-format plist > "$receipt"
  if [[ "$(/usr/libexec/PlistBuddy -c 'Print :status' "$receipt")" != "Accepted" ]]; then
    /usr/libexec/PlistBuddy -c 'Print :id' "$receipt" >&2 || true
    fail "Apple did not accept $(basename "$target"). Review the submission with notarytool log."
  fi
  xcrun stapler staple "$target"
  xcrun stapler validate "$target"
}

verify_mac_signature() {
  local details
  codesign --verify --deep --strict "$1"
  details="$(codesign -dvvv "$1" 2>&1)"
  grep -Fxq "Authority=$NOVELAI_MAC_APP_IDENTITY" <<< "$details" ||
    fail "Unexpected Developer ID signer on $(basename "$1")."
  grep -Fxq "TeamIdentifier=$MAC_TEAM" <<< "$details" || fail "Unexpected signing team."
  grep -q '^Timestamp=' <<< "$details" || fail "Missing trusted timestamp."
  if [[ "$1" == *.app ]]; then
    grep -Eq '^CodeDirectory .*flags=.*runtime' <<< "$details" || fail "Hardened runtime is missing."
    codesign -d --entitlements - --xml "$1" > "$STAGING/mac-entitlements.plist"
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$STAGING/mac-entitlements.plist")" == true ]] ||
      fail "App Sandbox entitlement is missing."
    if /usr/libexec/PlistBuddy -c 'Print :com.apple.security.get-task-allow' "$STAGING/mac-entitlements.plist" >/dev/null 2>&1; then
      fail "Release must omit com.apple.security.get-task-allow."
    fi
  fi
}

sign_and_notarize_app() {
  local sparkle="$MAC_APP/Contents/Frameworks/Sparkle.framework/Versions/B"
  local options=(--force --sign "$NOVELAI_MAC_APP_IDENTITY" --timestamp --options runtime)
  # Reuse the built app's expanded sandbox entitlements. Passing the source
  # plist to codesign would leave literal $(PRODUCT_BUNDLE_IDENTIFIER) names.
  codesign -d --entitlements - --xml "$MAC_APP" > "$STAGING/expanded.plist"
  codesign "${options[@]}" "$sparkle/XPCServices/Installer.xpc"
  codesign "${options[@]}" --preserve-metadata=entitlements "$sparkle/XPCServices/Downloader.xpc"
  codesign "${options[@]}" "$sparkle/Autoupdate"
  codesign "${options[@]}" "$sparkle/Updater.app"
  sign_frameworks "$MAC_APP/Contents/Frameworks" --sign "$NOVELAI_MAC_APP_IDENTITY" --timestamp --options runtime
  codesign --force --sign "$NOVELAI_MAC_APP_IDENTITY" --timestamp --options runtime \
    --entitlements "$STAGING/expanded.plist" "$MAC_APP"
  verify_mac_signature "$MAC_APP"
  # ZIP archives cannot be stapled. Staple the enclosed app first and
  # create all three distribution formats from the same app.
  ditto -c -k --keepParent "$MAC_APP" "$STAGING/notary-app.zip"
  notarize "$STAGING/notary-app.zip" "$MAC_APP"
  spctl --assess --type execute "$MAC_APP"
}

sign_and_verify_packages() {
  local bundle_id unpacked_app
  ditto -x -k "$ZIP_FILE" "$STAGING/zip-check"
  unpacked_app="$STAGING/zip-check/NovelAI Desktop.app"
  verify_mac_signature "$unpacked_app"
  xcrun stapler validate "$unpacked_app"

  bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$MAC_APP/Contents/Info.plist")"
  codesign --force --timestamp --sign "$NOVELAI_MAC_APP_IDENTITY" --identifier "$bundle_id.dmg" "$DMG"
  notarize "$DMG" "$DMG"
  verify_mac_signature "$DMG"
  spctl --assess --type open --context context:primary-signature "$DMG"

  pkgbuild --component "$MAC_APP" --install-location /Applications \
    --sign "$NOVELAI_MAC_INSTALLER_IDENTITY" --timestamp "$PKG"
  notarize "$PKG" "$PKG"
  pkgutil --check-signature "$PKG" > "$STAGING/pkg-signature.txt"
  grep -Fq "$NOVELAI_MAC_INSTALLER_IDENTITY" "$STAGING/pkg-signature.txt" ||
    fail "Unexpected installer signer."
  spctl --assess --type install "$PKG"
}

sign_and_verify_ios() {
  local app="$STAGING/ios-signed/Payload/Runner.app" ipa="$OUT_DIR/NovelAI-Studio-iOS-signed.ipa"
  local extracted="$STAGING/ipa-check/Payload/Runner.app"
  local profile="$STAGING/ios-profile.plist" entitlements="$STAGING/ios-entitlements.plist"
  ditto "$IOS_APP" "$app"
  cp "$NOVELAI_IOS_PROFILE" "$app/embedded.mobileprovision"
  security cms -D -i "$app/embedded.mobileprovision" -o "$profile"
  python3 scripts/ios_adhoc_entitlements.py "$profile" "$app/Info.plist" "$entitlements"
  sign_frameworks "$app/Frameworks" --sign "$NOVELAI_IOS_SIGN_IDENTITY" --timestamp=none
  codesign --force --sign "$NOVELAI_IOS_SIGN_IDENTITY" --timestamp=none \
    --generate-entitlement-der --entitlements "$entitlements" "$app"
  (cd "$STAGING/ios-signed" && zip -qry "$ipa" Payload)
  unzip -q "$ipa" -d "$STAGING/ipa-check"
  cmp "$extracted/embedded.mobileprovision" "$NOVELAI_IOS_PROFILE"
  codesign --verify --deep --strict "$extracted"
  codesign -d --extract-certificates "$STAGING/ios-cert-" --entitlements - --xml "$extracted" \
    > "$STAGING/ios-embedded.plist"
  [[ "$(shasum -a 1 "$STAGING/ios-cert-0" | awk '{print toupper($1)}')" == "$NOVELAI_IOS_SIGN_IDENTITY" ]] ||
    fail "Unexpected leaf certificate on the signed iOS app."
  python3 scripts/ios_adhoc_entitlements.py "$profile" "$extracted/Info.plist" \
    "$STAGING/ios-embedded.plist" --verify
}
