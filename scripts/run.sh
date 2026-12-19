#!/usr/bin/env bash
# Build the app and run it: on Chromium (default), on the stub engine (--stub), or launch bare Chromium (--chromium).
#
# Environment:
#   ODY_DATA_DIRECTORY  Run against a separate data directory; Chromium's profile goes in its Chromium/ folder.
#   ODY_ASSEMBLE_ONLY=1 Assemble the bundle without launching it.
set -euo pipefail
# shellcheck source=lib/chromium.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/chromium.sh"
# shellcheck source=lib/bundle.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/bundle.sh"

mode=live
case "${1:-}" in
  -h|--help)
    cat <<'HELP'
Usage: scripts/run.sh [--stub|--chromium] [Chromium arguments]

Default: build the Swift app, assemble .build/native/Ody.app around the Chromium build and open it.
--stub      Build and open the app on the stub engine; needs no Chromium build.
--chromium  Open the bare Chromium build, for comparison.
HELP
    exit 0
    ;;
  --stub) mode=stub; shift ;;
  --chromium) mode=chromium; shift ;;
esac

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || die "this setup currently supports Apple silicon Macs"

if [[ "$mode" == chromium ]]; then
  [[ -x "$chromium_app/Contents/MacOS/Chromium" ]] || die "Chromium has not been built here. Run scripts/build.sh first"
  exec open -n "$chromium_app" --args --user-data-dir="$chromium_root/user-data" --use-mock-keychain "$@"
fi

output="$repo_root/.build/native"
bundle="$output/Ody.app"
# Rebuilding replaces the bundle under the running app, and open would only bring that app forward.
if pgrep -f "^$bundle/Contents/MacOS/Ody" >/dev/null; then
  die "Ody is already running from $bundle; quit it first"
fi
log "building the app"
executable="$(build_app debug)"

rm -rf "$bundle"
if [[ "$mode" == live ]]; then
  assemble_live_bundle "$executable" "$bundle"
else
  log "assembling $bundle on the stub engine"
  mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
  cp "$executable" "$bundle/Contents/MacOS/Ody"
  cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>org.odybrowser.Ody.stub</string>
  <key>CFBundleName</key><string>Ody</string>
  <key>CFBundleDisplayName</key><string>Ody</string>
  <key>CFBundleExecutable</key><string>Ody</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>CFBundleURLSchemes</key><array><string>http</string><string>https</string></array>
  </dict></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
fi
finish_bundle "$executable" "$bundle"
if [[ "$mode" == live && -f "$signing_profile" ]]; then
  sign_development "$bundle"
else
  sign "$bundle"
fi

[[ "${ODY_ASSEMBLE_ONLY-${OA_ASSEMBLE_ONLY:-0}}" == "1" ]] && exit 0
data_directory="${ODY_DATA_DIRECTORY-${OA_DATA_DIRECTORY:-}}"
engine="${ODY_ENGINE-${OA_ENGINE:-}}"
launch=(open)
[[ -z "$engine" ]] || launch+=(--env "ODY_ENGINE=$engine")
if [[ -n "$data_directory" ]]; then
  "${launch[@]}" -n --env "ODY_DATA_DIRECTORY=$data_directory" "$bundle" --args -ApplePersistenceIgnoreState YES "$@"
else
  "${launch[@]}" "$bundle" --args "$@"
fi
