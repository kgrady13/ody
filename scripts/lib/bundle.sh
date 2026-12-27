# shellcheck shell=bash
# Building the Swift app and assembling its bundle, for run.sh and package.sh. Source it after chromium.sh.

chromium_app="$chromium_src/$chromium_out/Chromium.app"
staged_bundle="${ARCY_STAGED_BUNDLE:-$repo_root/.local/staged/Arcy.app}"

# Ad-hoc until Ody has a Developer ID: its identity goes here, with the hardened runtime and timestamp that
# notarization asks for.
sign() { codesign --force --sign - "$@"; }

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
  # Where the app looks for a newer build of itself, by date; see scripts/stage.sh.
  plutil -replace ArcyBuildDate -integer "$(date +%s)" "$plist"
  plutil -replace ArcyStagedBundle -string "$staged_bundle" "$plist"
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
