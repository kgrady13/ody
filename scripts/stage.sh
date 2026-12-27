#!/usr/bin/env bash
# Build the app around the current Chromium build and leave it where a running Arcy offers it as an update.
set -euo pipefail
# shellcheck source=lib/chromium.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/chromium.sh"
# shellcheck source=lib/bundle.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/bundle.sh"

ODY_ASSEMBLE_ONLY=1 "$repo_root/scripts/run.sh"
bundle="$repo_root/.build/native/Arcy.app"
codesign --verify --deep --strict "$bundle" || die "$bundle does not verify; nothing staged"
# Copied beside its place first, so the app never sees half a bundle.
rm -rf "$staged_bundle.partial"
mkdir -p "$(dirname "$staged_bundle")"
ditto "$bundle" "$staged_bundle.partial"
rm -rf "$staged_bundle"
mv "$staged_bundle.partial" "$staged_bundle"
log "staged $(plutil -extract CFBundleShortVersionString raw "$staged_bundle/Contents/Info.plist") at $staged_bundle"
