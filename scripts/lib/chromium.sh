# shellcheck shell=bash
# Shared setup for scripts/*.sh. Source it; don't run it.

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
chromium_root="$repo_root/.local/chromium"
chromium_src="$chromium_root/src"
chromium_out="${CHROMIUM_OUT:-out/Release}"
patches_dir="$repo_root/chromium/patches"
version="$(tr -d '[:space:]' < "$repo_root/chromium/VERSION")"

# The DevTools frontend is a repository of its own inside the checkout, pinned by Chromium's DEPS, with its own series
# on a branch and base of the same names.
frontend_src="$chromium_src/third_party/devtools-frontend/src"
frontend_patches_dir="$patches_dir/devtools-frontend"
# FFmpeg is another, the same way.
ffmpeg_src="$chromium_src/third_party/ffmpeg"
ffmpeg_patches_dir="$patches_dir/ffmpeg"

patch_branch="ody-patches"
patch_base_ref="refs/ody/base"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export PATH="$chromium_root/depot_tools:$PATH"
export DEPOT_TOOLS_METRICS=0

log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "invalid chromium/VERSION"

require_checkout() {
  [[ -d "$chromium_src/.git" ]] || die "no Chromium checkout at $chromium_src; run scripts/build.sh"
}

lock_checkout() {
  local name=.ody-build-lock
  [[ ! -f "$chromium_root/.oa-checkout" ]] || name=.oa-build-lock
  checkout_lock="$chromium_root/$name"
  mkdir "$checkout_lock" 2>/dev/null || die "another checkout operation is running, or an interrupted one left $checkout_lock"
  trap 'rmdir "$checkout_lock"' EXIT
}

pinned_commit() {
  git -C "$chromium_src" rev-parse --verify --quiet "refs/tags/$version^{commit}"
}

# deps_pinned_commit <DEPS variable> [repository] [revision], the checkout at the pinned tag by default
deps_pinned_commit() {
  git -C "${2:-$chromium_src}" show "${3:-refs/tags/$version}:DEPS" | sed -n "s/^ *'$1': '\([0-9a-f]*\)',\$/\1/p"
}

frontend_pinned_commit() { deps_pinned_commit devtools_frontend_revision; }
ffmpeg_pinned_commit() { deps_pinned_commit ffmpeg_revision; }

# require_clean_tree [repository], the Chromium checkout by default. Submodules are left out: the frontend and FFmpeg
# are in Chromium's tree, each on its own branch, and are checked on their own.
require_clean_tree() {
  local repo="${1:-$chromium_src}"
  [[ -z "$(git -C "$repo" status --porcelain --untracked-files=no --ignore-submodules=all)" ]] ||
    die "$repo has uncommitted changes. Commit them on $patch_branch and run scripts/patches.sh export, or discard them"
}

# range_patch_ids <range> [repository]
range_patch_ids() {
  git -C "${2:-$chromium_src}" log --reverse -p --format='commit %H' "$1" | git patch-id --stable | cut -d' ' -f1
}

# format_series <range> <output directory>, in the series' repository
format_series() {
  git -c diff.noprefix=false -c diff.mnemonicPrefix=false -c diff.relative=false \
    format-patch --quiet --zero-commit --no-signature --no-numbered --full-index \
    --output-directory "$2" "$1"
}

# series_patch_ids [patch directory]
series_patch_ids() {
  local patch
  for patch in "${1:-$patches_dir}"/*.patch; do
    [[ -e "$patch" ]] || continue
    git patch-id --stable < "$patch" | cut -d' ' -f1
  done
}

link_core() {
  local link="$chromium_src/ody"
  if [[ -e "$link" && ! -L "$link" ]]; then
    die "$link exists and is not a symlink; move it away"
  fi
  ln -sfn "$repo_root/core" "$link"
  local exclude
  exclude="$(git -C "$chromium_src" rev-parse --path-format=absolute --git-path info/exclude)"
  mkdir -p "$(dirname "$exclude")"
  grep -qxF "/ody" "$exclude" 2>/dev/null || printf '/ody\n' >> "$exclude"
}

apply_patches() {
  local base frontend_base ffmpeg_base
  base="$(pinned_commit)" || die "tag $version is missing from the checkout"
  frontend_base="$(frontend_pinned_commit)"
  [[ -n "$frontend_base" ]] || die "Chromium $version's DEPS pins no DevTools frontend"
  ffmpeg_base="$(ffmpeg_pinned_commit)"
  [[ -n "$ffmpeg_base" ]] || die "Chromium $version's DEPS pins no FFmpeg"
  apply_series "$chromium_src" "$patches_dir" "$base"
  apply_series "$frontend_src" "$frontend_patches_dir" "$frontend_base"
  apply_series "$ffmpeg_src" "$ffmpeg_patches_dir" "$ffmpeg_base"
  cd "$chromium_src"
}

# apply_series <repository> <patch directory> <base commit>
apply_series() {
  local repo="$1" dir="$2" base="$3"
  cd "$repo"
  [[ ! -d "$(git rev-parse --git-path rebase-apply)" ]] ||
    die "a git am is in progress in $repo; finish it (git am --continue) or abort it (git am --abort)"
  require_clean_tree "$repo"
  local series_ids
  series_ids="$(series_patch_ids "$dir")"
  if git rev-parse --verify --quiet "refs/heads/$patch_branch" > /dev/null; then
    local old_base branch_ids="unknown base"
    old_base="$(git rev-parse --verify --quiet "$patch_base_ref" || true)"
    [[ -z "$old_base" ]] || branch_ids="$(range_patch_ids "$old_base..$patch_branch" "$repo")"
    if [[ "$old_base" == "$base" && "$branch_ids" == "$series_ids" ]]; then
      git checkout --quiet "$patch_branch"
      return 0
    fi
    local unsaved="$branch_ids"
    [[ -z "$old_base" ]] || unsaved="$(comm -23 <(sort <<< "$branch_ids") <(sort <<< "$series_ids"))"
    if [[ -n "$unsaved" && "${FORCE:-0}" != "1" ]]; then
      die "$patch_branch in $repo has commits that are not in ${dir#"$repo_root"/}. Run scripts/patches.sh export to keep them, or rerun with FORCE=1 to drop them"
    fi
  fi
  log "rebuilding $patch_branch in ${repo#"$chromium_root"/} on $(git rev-parse --short "$base")"
  git update-ref "$patch_base_ref" "$base"
  git checkout --quiet -B "$patch_branch" "$base"
  shopt -s nullglob
  local patches=("$dir"/*.patch)
  shopt -u nullglob
  ((${#patches[@]})) || return 0
  git am --quiet --3way "${patches[@]}" ||
    die "a patch did not apply. Resolve it in $repo, run git am --continue, then scripts/patches.sh export"
  log "applied ${#patches[@]} patch(es)"
}
