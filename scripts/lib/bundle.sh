# shellcheck shell=bash
# Building the Swift app and assembling its bundle, for run.sh and package.sh. Source it after chromium.sh.

chromium_app="$chromium_src/$chromium_out/Chromium.app"

# Ad-hoc until Ody has a Developer ID: its identity goes here, with the hardened runtime and timestamp that
# notarization asks for.
sign_identity=-
sign() { codesign --force --sign "$sign_identity" "$@"; }

# The Mac development profile that lets this Mac run Arcy with restricted entitlements. Without it run.sh signs ad hoc
# and the passkey dialog offers no Touch ID.
signing_profile="$repo_root/.local/signing/Arcy.provisionprofile"

# sign_nested <bundle>: everything inside the app, inside out, in the order of Chromium's sign_chrome.py. Sparkle's
# parts go in the order its documentation signs them.
sign_nested() {
  local bundle="$1" code
  local versioned="$bundle/Contents/Frameworks/Chromium Framework.framework/Versions/$version"
  for code in "$versioned"/Libraries/*.dylib "$versioned"/Helpers/*; do
    sign "$code"
  done
  sign "$bundle/Contents/Frameworks/Chromium Framework.framework"
  local sparkle="$bundle/Contents/Frameworks/Sparkle.framework"
  sign "$sparkle/Versions/B/XPCServices/Installer.xpc"
  sign --preserve-metadata=entitlements "$sparkle/Versions/B/XPCServices/Downloader.xpc"
  sign "$sparkle/Versions/B/Autoupdate"
  sign "$sparkle/Versions/B/Updater.app"
  sign "$sparkle"
  sign "$bundle/Contents/MacOS/arcy-mcp"
}

branding() { sed -n "s/^$1=//p" "$chromium_src/chrome/app/theme/chromium/BRANDING"; }

# sign_development <bundle>
sign_development() {
  local bundle="$1" work decoded entitlements team expires
  local browser_passkeys=com.apple.developer.web-browser.public-key-credential
  work="$(mktemp -d)"
  decoded="$work/profile.plist"
  entitlements="$work/entitlements.plist"
  security cms -D -i "$signing_profile" -o "$decoded"
  expires="$(plutil -extract ExpirationDate raw "$decoded")"
  # macOS refuses to open an app whose profile has expired.
  if [[ "$expires" < "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ]]; then
    log "$signing_profile expired on $expires; signing ad hoc, without Touch ID passkeys"
    rm -rf "$work"
    sign "$bundle"
    return
  fi
  team="$(plutil -extract TeamIdentifier.0 raw "$decoded")"
  [[ "$team" == "$(branding MAC_TEAM_ID)" ]] || die "$signing_profile is for team $team, not the one Chromium is built for"
  plutil -create xml1 "$entitlements"
  plutil -insert 'com\.apple\.application-identifier' -string \
    "$team.$(plutil -extract CFBundleIdentifier raw "$bundle/Contents/Info.plist")" "$entitlements"
  plutil -insert 'com\.apple\.developer\.team-identifier' -string "$team" "$entitlements"
  # The group Chromium's Touch ID authenticator keeps passkeys in.
  plutil -insert keychain-access-groups -json "[\"$team.$(branding MAC_BUNDLE_ID).webauthn\"]" "$entitlements"
  # iCloud Keychain passkeys, once Apple grants them to the App ID and the profile is made again.
  if plutil -extract "Entitlements.${browser_passkeys//./\\.}" raw "$decoded" >/dev/null 2>&1; then
    plutil -insert "${browser_passkeys//./\\.}" -bool true "$entitlements"
  fi
  sign_identity="Apple Development"
  log "signing with $sign_identity for team $team"
  sign_nested "$bundle"
  cp "$signing_profile" "$bundle/Contents/embedded.provisionprofile"
  sign --entitlements "$entitlements" "$bundle"
  rm -rf "$work"
}

# build_app <debug|release> prints the executable's path.
build_app() {
  # Without an explicit Darwin sysroot the linker records the deployment target as the SDK, selecting legacy AppKit controls.
  local sdk_path bin
  sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
  local build=(swift build --package-path "$repo_root/ui" --scratch-path "$repo_root/.build/swift" -c "$1"
    -Xswiftc -Xclang-linker -Xswiftc "-isysroot$sdk_path")
  "${build[@]}" >&2
  bin="$("${build[@]}" --show-bin-path)"
  [[ -x "$bin/Ody" ]] || die "swift build produced no Ody executable"
  printf '%s\n' "$bin/Ody"
}

# assemble_live_bundle <executable> <bundle>
assemble_live_bundle() {
  local executable="$1" bundle="$2"
  [[ -d "$chromium_app" ]] || die "no $chromium_app; run scripts/build.sh"
  local framework="$chromium_app/Contents/Frameworks/Chromium Framework.framework/Chromium Framework"
  nm -gU "$framework" | grep -q " _ODYCoreMain$" || die "the Chromium framework has no ODYCoreMain; run scripts/build.sh"
  log "assembling $bundle around $chromium_app"
  ditto "$chromium_app" "$bundle"
  rm -f "$bundle/Contents/MacOS/Chromium"
  cp "$executable" "$bundle/Contents/MacOS/Ody"
  local plist="$bundle/Contents/Info.plist" key
  plutil -replace CFBundleExecutable -string Ody "$plist"
  plutil -replace CFBundleIdentifier -string org.odybrowser.Ody "$plist"
  plutil -replace CFBundleName -string Ody "$plist"
  plutil -replace CFBundleDisplayName -string Ody "$plist"
  plutil -remove CFBundleIconName "$plist"
  plutil -replace LSMinimumSystemVersion -string 14.0 "$plist"
  for key in NSLocationUsageDescription NSLocationWhenInUseUsageDescription NSLocationAlwaysUsageDescription \
    NSLocationAlwaysAndWhenInUseUsageDescription; do
    plutil -replace "$key" -string "Websites may use your location for features on their site." "$plist"
  done
  plutil -replace NSCameraUsageDescription -string "Websites may use your camera for features on their site." "$plist"
  plutil -replace NSMicrophoneUsageDescription -string "Websites may use your microphone for features on their site." \
    "$plist"
}

# finish_bundle <executable> <bundle>: what the live and stub bundles share.
finish_bundle() {
  local executable="$1" bundle="$2"
  cp "$repo_root/ui/AppIcon.icns" "$bundle/Contents/Resources/app.icns"
  plutil -replace CFBundleIconFile -string app.icns "$bundle/Contents/Info.plist"
  plutil -replace OdyOutlookClientID -string \
    "${ODY_OUTLOOK_CLIENT_ID-${OA_OUTLOOK_CLIENT_ID-c5787d3e-5f9c-49af-aace-4f653aed9a5b}}" "$bundle/Contents/Info.plist"
  # SwiftPM leaves Sparkle.framework beside the executable, which looks for it here.
  mkdir -p "$bundle/Contents/Frameworks"
  ditto "$(dirname "$executable")/Sparkle.framework" "$bundle/Contents/Frameworks/Sparkle.framework"
  local resources
  for resources in Ody_Ody DomainParser_DomainParser; do
    ditto "$(dirname "$executable")/$resources.bundle" "$bundle/Contents/Resources/$resources.bundle"
  done
  # The stdio helper MCP clients launch; it relays to the app's socket.
  cp "$(dirname "$executable")/arcy-mcp" "$bundle/Contents/MacOS/arcy-mcp"
  sign "$bundle/Contents/MacOS/arcy-mcp"
}
