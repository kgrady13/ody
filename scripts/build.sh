#!/usr/bin/env bash
# Prepare the pinned upstream Chromium checkout and build it incrementally.
set -euo pipefail

# shellcheck source=lib/chromium.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/chromium.sh"
check_only=false
official=false

for arg in "$@"; do
  case "$arg" in
    -h|--help)
      cat <<'HELP'
Usage: scripts/build.sh [--check] [--official]

Download Chromium and its tools on the first run, link core/ as src/ody, apply chromium/patches,
then build incrementally. --check checks prerequisites without downloading, building or changing files.
The checkout and build output are stored in .local/chromium inside this repository.

--official builds the engine that scripts/package.sh packages, from chromium/args.official.gn into out/Official
beside the development build. Its first build takes about as long as the development build's did.
HELP
      exit 0
      ;;
    --check) check_only=true ;;
    --official) official=true ;;
    *) die "unknown argument: $arg; use --help" ;;
  esac
done

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] ||
  die "this setup currently supports Apple silicon Macs"
[[ "$chromium_root" != *[[:space:]]* ]] ||
  die "Chromium requires a checkout path without spaces"
[[ -d "$DEVELOPER_DIR" ]] || die "install Xcode at /Applications/Xcode.app, or set DEVELOPER_DIR"
xcodebuild -version >/dev/null 2>&1 ||
  die "open Xcode and finish its first-launch setup, then retry"
xcrun --sdk macosx --show-sdk-path >/dev/null || die "Xcode's macOS SDK is missing"
git --version >/dev/null || die "Git is missing"

checkout_marker=.ody-checkout
checkout_label='Ody Chromium developer checkout'
synced_revision=.ody-synced-revision
if [[ -f "$chromium_root/.oa-checkout" ]]; then
  # Older scripts can still use this checkout. Both versions must take the same lock and record the same upstream pin.
  checkout_marker=.oa-checkout
  checkout_label='Oa Chromium developer checkout'
  synced_revision=.oa-synced-revision
fi
if [[ -e "$chromium_root" ]]; then
  [[ -d "$chromium_root" ]] || die "$chromium_root is not a directory"
  if [[ -f "$chromium_root/$checkout_marker" ]]; then
    [[ "$(cat "$chromium_root/$checkout_marker")" == "$checkout_label" ]] || die "$chromium_root has an unrecognized checkout marker"
  elif [[ -n "$(ls -A "$chromium_root")" ]]; then
    die "$chromium_root already contains files from another setup. Move that checkout aside before building with these scripts"
  fi
fi

if "$check_only"; then
  xcrun metal --version >/dev/null 2>&1 ||
    die "Metal tools are missing; scripts/build.sh will download them, or run: xcodebuild -downloadComponent MetalToolchain"
  log "Prerequisites ready for Chromium $version. Checkout: $chromium_root"
  exit 0
fi

mkdir -p "$chromium_root"
chromium_root="$(cd "$chromium_root" && pwd -P)"
lock_checkout
printf '%s\n' "$checkout_label" > "$chromium_root/$checkout_marker"

if ! xcrun metal --version >/dev/null 2>&1; then
  log "Downloading Xcode's Metal tools"
  xcodebuild -downloadComponent MetalToolchain
  xcrun metal --version >/dev/null 2>&1 || die "Metal tools are still unavailable"
fi

if [[ ! -d "$chromium_root/depot_tools/.git" ]]; then
  log "Downloading Chromium's build tools"
  git clone https://chromium.googlesource.com/chromium/tools/depot_tools.git "$chromium_root/depot_tools"
fi
cd "$chromium_root"

saved_version=''
saved_commit=''
if [[ -f "$synced_revision" ]]; then
  read -r saved_version saved_commit < "$synced_revision"
fi
if [[ "$saved_version" != "$version" || ! -d src/.git ]]; then
  revision="refs/tags/$version"
  if [[ -d src/.git ]]; then
    require_clean_tree
    git -C src checkout --quiet --detach
    for dep in "$frontend_src" "$ffmpeg_src"; do
      if [[ -e "$dep/.git" ]]; then
        require_clean_tree "$dep"
        git -C "$dep" checkout --quiet --detach
      fi
    done
    # For a tag an existing checkout lacks, gclient fetches every branch, which Google's server doesn't send to a
    # checkout without history. It fetches nothing for a commit that is already here.
    git -C src fetch --quiet --depth=1 --no-tags origin "refs/tags/$version:refs/tags/$version"
    revision="$(git -C src rev-parse "refs/tags/$version^{commit}")"
  fi
  log "Downloading Chromium $version and its dependencies; the first download can take hours"
  gclient config --managed --name=src https://chromium.googlesource.com/chromium/src.git
  caffeinate -i gclient sync --no-history --revision "src@$revision"
  saved_commit="$(git -C src rev-parse HEAD)"
  printf '%s %s\n' "$version" "$saved_commit" > "$synced_revision"
fi

git -C src merge-base --is-ancestor "$saved_commit" HEAD ||
  die "this checkout is no longer based on the recorded Chromium revision"
link_core
apply_patches
cd "$chromium_src"
out=out/Release
args="$repo_root/chromium/args.gn"
if "$official"; then
  out=out/Official
  args="$repo_root/chromium/args.official.gn"
  # What gclient's checkout_pgo_profiles hooks run. This checkout is made without them, and gn gen fails without
  # Chrome's profile.
  log "Fetching Chrome's optimisation profiles"
  python3 tools/update_pgo_profiles.py --target=mac-arm update \
    --gs-url-base=chromium-optimization-profiles/pgo_profiles
  python3 v8/tools/builtins-pgo/download_profiles.py download --depot-tools third_party/depot_tools \
    --check-v8-revision --quiet
fi
mkdir -p "$out"
if ! cmp -s "$args" "$out/args.gn" || [[ ! -f "$out/build.ninja" ]]; then
  cp "$args" "$out/args.gn"
  log 'Generating build files'
  gn gen "$out"
fi
log 'Building Chromium at low CPU priority; later builds reuse this checkout and build output'
nice -n 19 caffeinate -i autoninja -C "$out" chrome
[[ -x "$out/Chromium.app/Contents/MacOS/Chromium" ]] || die "the build did not produce Chromium.app"
if "$official"; then
  log "Build complete. Package with: $repo_root/scripts/package.sh <version>"
else
  log "Build complete. Launch with: $repo_root/scripts/run.sh"
fi
