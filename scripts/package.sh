#!/usr/bin/env bash
# Package the app on the Chromium build as a disk image for other Macs.
set -euo pipefail
: "${CHROMIUM_OUT:=out/Official}"
# shellcheck source=lib/chromium.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/chromium.sh"
# shellcheck source=lib/bundle.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/bundle.sh"

case "${1:-}" in
  -h|--help|'')
    cat <<'HELP'
Usage: scripts/package.sh <version> [build]

Build the Swift app for release, assemble Ody.app around the official Chromium build (scripts/build.sh --official)
and write .build/dist/Ody-<version>.dmg. The version is Ody's own, such as 0.1.0. The build number is what an update
is compared by; it is the commit count unless given.
The image is ad-hoc signed, so another Mac opens it only after Open Anyway in Privacy & Security settings.

The build checks the feed for newer builds, and the update that brings other builds to this one is written too:
.build/dist/Ody-<version>-<build>.zip and its feed, .build/dist/updates.xml. Signing that update needs the private
half of the update key; on a Mac without it, set ODY_UPDATE_PUBLIC_KEY to nothing to package without the updater.

Environment:
  CHROMIUM_OUT           The Chromium build to package. Default: out/Official; out/Release is the development build.
  ODY_UPDATE_PUBLIC_KEY  The public EdDSA key updates are verified with. Default: Ody's release key. Empty: the
                         build has no updater.
  ODY_UPDATE_KEY_FILE    The private key's file, to sign the update with. Default: the key in the login keychain.
  ODY_UPDATE_FEED_URL    The feed the build checks. Default: https://odybrowser.com/updates.xml
HELP
    exit 0
    ;;
esac
[[ $# -le 2 ]] || die "too many arguments; use --help"
app_version="$1"
[[ "$app_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version must look like 0.1.0"
build_number="${2:-$(git -C "$repo_root" rev-list --count HEAD)}"
[[ "$build_number" =~ ^[0-9]+$ ]] || die "the build must be a number"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || die "this setup currently supports Apple silicon Macs"
[[ -d "$chromium_app" ]] ||
  die "no $chromium_app; run scripts/build.sh --official, or set CHROMIUM_OUT=out/Release for the development build"

output="$repo_root/.build/dist"
stage="$output/Ody"
bundle="$stage/Ody.app"
image="$output/Ody-$app_version.dmg"
# As Arc's feed at releases.arc.net/updates.xml and its Arc-<version>-<build>.zip archives.
# The release key's public half; the private one stays in the login keychain of the Mac that packages releases.
public_key="${ODY_UPDATE_PUBLIC_KEY-eDjeBP2yYS9oZLs+pR28csRJvBvVy0/ezwVG9ave9oY=}"
feed_url="${ODY_UPDATE_FEED_URL:-https://odybrowser.com/updates.xml}"
archive="$output/Ody-$app_version-$build_number.zip"
feed="$output/updates.xml"

log "building the app"
executable="$(build_app release)"
rm -rf "$stage" "$image" "$output/plain.dmg" "$archive" "$feed"
mkdir -p "$stage"
assemble_live_bundle "$executable" "$bundle"
finish_bundle "$executable" "$bundle"
plist="$bundle/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$app_version" "$plist"
plutil -replace CFBundleVersion -string "$build_number" "$plist"
if [[ -n "$public_key" ]]; then
  # Arc's updater keys and values: Sparkle checks every eight hours and downloads what it finds without asking.
  plutil -replace SUFeedURL -string "$feed_url" "$plist"
  plutil -replace SUPublicEDKey -string "$public_key" "$plist"
  plutil -replace SUEnableAutomaticChecks -bool true "$plist"
  plutil -replace SUAutomaticallyUpdate -bool true "$plist"
  plutil -replace SUScheduledCheckInterval -integer 28800 "$plist"
else
  log "ODY_UPDATE_PUBLIC_KEY is empty: this build will not update itself"
fi

# Inside out, in the order of Chromium's sign_chrome.py: the build's linker signatures alone fail strict verification.
# Sparkle's parts go in the order its documentation signs them.
log "signing"
versioned="$bundle/Contents/Frameworks/Chromium Framework.framework/Versions/$version"
for code in "$versioned"/Libraries/*.dylib "$versioned"/Helpers/*; do
  sign "$code"
done
sign "$bundle/Contents/Frameworks/Chromium Framework.framework"
sparkle="$bundle/Contents/Frameworks/Sparkle.framework"
sign "$sparkle/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$sparkle/Versions/B/XPCServices/Downloader.xpc"
sign "$sparkle/Versions/B/Autoupdate"
sign "$sparkle/Versions/B/Updater.app"
sign "$sparkle"
sign "$bundle"

if [[ -n "$public_key" ]]; then
  log "writing $archive and $feed"
  ditto -c -k --sequesterRsrc --keepParent "$bundle" "$archive"
  # Prints the enclosure's sparkle:edSignature and length attributes.
  signature="$("$repo_root/.build/swift/artifacts/sparkle/Sparkle/bin/sign_update" \
    ${ODY_UPDATE_KEY_FILE:+--ed-key-file "$ODY_UPDATE_KEY_FILE"} "$archive")" ||
    die "the update was not signed; without the private key, set ODY_UPDATE_PUBLIC_KEY= to package without the updater"
  # sign_update signs with the key it finds and never compares it with the one the build verifies updates by.
  swift "$repo_root/scripts/lib/update_signature.swift" "$public_key" \
    "$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' <<< "$signature")" "$archive" || {
    rm -f "$archive"
    die "the update's signature does not verify with ODY_UPDATE_PUBLIC_KEY; it was signed with another key"
  }
  cat > "$feed" <<FEED
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    <channel>
        <title>New Version Available</title>
        <item>
            <title>New Version Available</title>
            <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
            <sparkle:version>$build_number</sparkle:version>
            <sparkle:shortVersionString>$app_version ($build_number)</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>14.0.0</sparkle:minimumSystemVersion>
            <enclosure url="https://github.com/odybrowser/ody/releases/download/v$app_version/$(basename "$archive")" $signature type="application/octet-stream"/>
        </item>
    </channel>
</rss>
FEED
fi

# hdiutil create -srcfolder mounts its volume where Finder and Spotlight see it, and fails when the volume is still
# busy at unmount. hdiutil makehybrid needs no mount but adds Finder information that breaks the signature.
log "writing $image"
ln -s /Applications "$stage/Applications"
cp "$repo_root/scripts/dmg/background.png" "$stage/.background.png"
cp "$repo_root/ui/AppIcon.icns" "$stage/.VolumeIcon.icns"
plain="$output/plain.dmg"
volume="$output/volume"
trap 'hdiutil detach -quiet -force "$volume" 2>/dev/null || true; rm -f "$plain"' EXIT
megabytes="$(du -sm "$stage" | cut -f1)"
hdiutil create -quiet -size "$((megabytes + 50))m" -fs HFS+ -volname Ody "$plain"
hdiutil attach -quiet -nobrowse -mountpoint "$volume" "$plain"
ditto "$stage" "$volume"
SetFile -a C "$volume"
PYTHONPATH="$chromium_src/third_party/ds_store/src/src:$chromium_src/third_party/mac_alias/src/src" \
  python3 -B "$repo_root/scripts/dmg/layout.py" "$volume"
codesign --verify --deep --strict "$volume/Ody.app"
hdiutil detach -quiet "$volume"
hdiutil convert -quiet "$plain" -format ULMO -o "$image"
log "done: $image ($(du -h "$image" | cut -f1))"
