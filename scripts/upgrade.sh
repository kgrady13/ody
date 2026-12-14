#!/usr/bin/env bash
# Find the Chrome Stable to move to and check the patch series against it. Needs no Chromium checkout, only git, curl
# and jq, so it runs on Linux too.
set -euo pipefail
# shellcheck source=lib/chromium.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/chromium.sh"

work="${ODY_UPGRADE_DIR:-$repo_root/.local/upgrade}"
out="$work/out"
releases_url=https://versionhistory.googleapis.com/v1/chrome/platforms/mac_arm64/channels/stable/versions/all/releases
chromium_url=https://chromium.googlesource.com/chromium/src.git
# Google's host times out serving file contents by ID from chromium/src; GitHub's mirror serves them. Git checks every
# object against its ID, and the tag's commit comes from Google, so the mirror can't hand over other contents.
chromium_contents_url=https://github.com/chromium/chromium.git
frontend_url=https://chromium.googlesource.com/devtools/devtools-frontend.git
ffmpeg_url=https://chromium.googlesource.com/chromium/third_party/ffmpeg.git
delegate_header=content/public/browser/web_contents_delegate.h

usage() {
  cat <<'HELP'
Usage: scripts/upgrade.sh resolve
       scripts/upgrade.sh check <version> [series directory]

resolve  Print the pinned version, Chrome Stable at full rollout on Apple silicon Macs, and a newer version in early
         rollout with the percentage of Macs it is offered to.
check    Apply the series to <version> in scratch repositories under .local/upgrade and write out/report.md there:
         which patches apply directly, which merge and which need review. When all apply, out/patches holds the
         series as scripts/patches.sh export would write it. The series is chromium/patches unless another
         directory of the same layout is given. Nothing is compiled.
HELP
}

retry() {
  local attempt
  for attempt in 1 2 3; do
    "$@" && return 0
    sleep $((attempt * 5))
  done
  return 1
}

resolve() {
  local full live stable early
  full="$(curl -fsS --retry 3 "$releases_url?filter=fraction=1&order_by=version%20desc")"
  live="$(curl -fsS --retry 3 "$releases_url?filter=endtime=none&order_by=version%20desc")"
  stable="$(jq -r 'def v: split(".") | map(tonumber); [.releases[].version] | max_by(v) // empty' <<< "$full")"
  [[ "$stable" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || die "no Stable release at full rollout in Google's version history"
  early="$(jq -r --arg stable "$stable" '
    def v: split(".") | map(tonumber);
    [.releases[] | select(.fraction > 0 and .fraction < 1 and (.version | v) > ($stable | v))] | max_by(.version | v)
    | select(.) | "\(.version) \(.fraction * 100)"' <<< "$live")"
  [[ -z "$early" || "$early" =~ ^[0-9]+(\.[0-9]+){3}\ [0-9.]+$ ]] || die "unexpected early rollout: $early"
  printf 'pinned=%s\nstable=%s\nearly=%s\nearly_percent=%s\n' "$version" "$stable" "${early% *}" "${early#* }"
}

# scratch_repo <name> <url> [url for file contents]. Holds commits and trees only; file contents come one batch at a
# time for the paths the series touch.
scratch_repo() {
  rm -rf "${work:?}/$1"
  git init --quiet "$work/$1"
  cd "$work/$1"
  local remote
  for remote in "origin $2" "contents ${3:-$2}"; do
    git config "remote.${remote% *}.url" "${remote#* }"
    git config "remote.${remote% *}.promisor" true
    git config "remote.${remote% *}.partialclonefilter" blob:none
  done
  git config user.name "Ody upgrade check"
  git config user.email upgrade-check@odybrowser.invalid
  git config core.sparseCheckout true
  git config core.sparseCheckoutCone false
  git config maintenance.auto false
  git config gc.auto 0
  git config advice.mergeConflict false
  # A merge that looks for renames reads every file of the release, which this repository doesn't have. A file moved
  # upstream reads as gone here, where the checkout on a Mac may follow it.
  git config merge.renames false
}

# series_paths <patch directory>...
series_paths() {
  local dir
  for dir in "$@"; do
    [[ -d "$dir" ]] || continue
    find "$dir" -maxdepth 1 -name '*.patch' -exec awk '/^diff --git /{print substr($3, 3); print substr($4, 3)}' {} +
  done | sort -u
}

# fetch_contents <commit>, for the paths of the sparse checkout
fetch_contents() {
  local wanted
  wanted="$(sed 's|^/||' .git/info/sparse-checkout | tr '\n' '\0' | xargs -0 git ls-tree -r "$1" -- |
    awk '$2 == "blob" {print $3}' | git cat-file --batch-check | awk '$2 == "missing" {print $1}')"
  [[ -n "$wanted" ]] || return 0
  GIT_NO_LAZY_FETCH=0 retry git -c fetch.negotiationAlgorithm=noop fetch --quiet contents --no-tags \
    --no-write-fetch-head --recurse-submodules=no --filter=blob:none --stdin <<< "$wanted" ||
    die "could not fetch file contents for $1"
}

# check_series <name> <old commit> <new commit> <pinned series> <series> <export directory> [path]..., in a scratch
# repository that has both commits. The pinned series is applied to the old commit first: a three-way merge needs the
# files a patch was written against, and those of a later patch exist only once the earlier ones have applied.
check_series() {
  local name="$1" old="$2" new="$3" pinned_series="$4" series="$5" export_dir="$6"
  shift 6
  { series_paths "$pinned_series" "$series"; printf '%s\n' .gitattributes .gitmodules "$@"; } |
    sed 's|^|/|' > .git/info/sparse-checkout
  shopt -s nullglob
  local pinned=("$pinned_series"/*.patch) patches=("$series"/*.patch)
  shopt -u nullglob

  fetch_contents "$old"
  git checkout --quiet --force -B pinned "$old"
  ((${#pinned[@]} == 0)) || git am --quiet --3way "${pinned[@]}" ||
    die "the $name series does not apply to the revision $version pins"

  fetch_contents "$new"
  git checkout --quiet --force -B target "$new"
  local patch number subject outcome detail before review=0
  for patch in "${patches[@]}"; do
    before="$(git rev-parse HEAD)"
    number="$(basename "$patch" | cut -d- -f1)"
    subject="$(git mailinfo /dev/null /dev/null < "$patch" | sed -n 's/^Subject: //p')"
    detail=''
    if git am --quiet "$patch" > /dev/null 2>&1; then
      outcome=direct
    else
      git am --abort
      if git am --quiet --3way "$patch" > /dev/null 2> "$work/am.err"; then
        outcome=merged
        [[ "$(git rev-parse HEAD)" != "$before" ]] || detail='already in this release, so dropped'
      else
        outcome=review
        review=$((review + 1))
        detail="$(git status --porcelain | awk '
          /^DU / {printf "%s`%s` is gone", sep, $2; sep = ", "; next}
          /^(UU|AA|UD|AU|UA|DD) / {printf "%s`%s`", sep, $2; sep = ", "}')"
        [[ -n "$detail" ]] || detail="$(grep -m1 -E '^(error|fatal):' "$work/am.err" || echo 'did not apply')"
        git am --abort
      fi
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$number" "$subject" "$outcome" "$detail" >> "$out/results.tsv"
  done
  printf '%s\t%s\t%s\n' "$name" "$old" "$new" >> "$out/pins.tsv"
  ((review > 0)) && return 0
  mkdir -p "$export_dir"
  ((${#patches[@]} == 0)) || format_series "$new..target" "$export_dir"
}

report() {
  local target="$1" header_change="$2"
  printf '## Chromium %s → %s\n\n' "$version" "$target"
  printf 'This checks whether the patches apply. Nothing is compiled: Chromium, Core and the app are unbuilt and\n'
  printf 'untested at this version.\n\n'
  awk -F'\t' '
    !($1 in seen) {seen[$1] = 1; names[++n] = $1}
    {count[$1, $4]++}
    $4 == "review" {review = review sprintf("| %s %s %s | %s |\n", $1, $2, $3, $5)}
    $4 == "merged" {merged = merged sprintf("%s%s %s%s", merged == "" ? "" : ", ", $1, $2, $5 == "" ? "" : " (" $5 ")")}
    END {
      print "| Series | Direct | Merged | Need review |\n| --- | ---: | ---: | ---: |"
      for (i = 1; i <= n; i++)
        printf "| %s | %d | %d | %d |\n", names[i], count[names[i], "direct"], count[names[i], "merged"], count[names[i], "review"]
      if (review != "") {
        printf "\n### Need review\n\n| Patch | Conflicts |\n| --- | --- |\n%s", review
        print "\nA patch after the first of these may have failed only because an earlier one was skipped."
      }
      if (merged != "") printf "\n### Merged\n\nApplied by a three-way merge, so worth reading over: %s.\n", merged
    }' <(sed 's/|/\\|/g' "$out/results.tsv")
  printf '\n### Upstream\n\n| Repository | %s | %s |\n| --- | --- | --- |\n' "$version" "$target"
  awk -F'\t' '{printf "| %s | `%s` | `%s` |\n", $1, substr($2, 1, 12), substr($3, 1, 12)}' "$out/pins.tsv"
  # shellcheck disable=SC2016
  [[ -z "$header_change" ]] ||
    printf '\n`%s` changed (%s): rerun `scripts/generate_forwarding_delegate.py` after the sync.\n' \
      "$delegate_header" "$header_change"
}

check() {
  local target="$1" series="${2:-$patches_dir}"
  [[ "$target" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || die "invalid version: $target"
  [[ -d "$series" ]] || die "no series at $series"
  series="$(cd "$series" && pwd -P)"
  # The scratch repositories must not pick up the user's Git settings, and must never fetch an object one at a time.
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_NO_LAZY_FETCH=1
  rm -rf "$out"
  mkdir -p "$out"

  log "Fetching Chromium $version and $target"
  scratch_repo src "$chromium_url" "$chromium_contents_url"
  local tag
  for tag in "$version" "$target"; do
    GIT_NO_LAZY_FETCH=0 retry git fetch --quiet --depth=1 --filter=blob:none --no-tags origin \
      "refs/tags/$tag:refs/tags/$tag" || die "could not fetch Chromium $tag"
  done
  log "Checking the Chromium series"
  check_series Chromium "$(git rev-parse "refs/tags/$version^{commit}")" "$(git rev-parse "refs/tags/$target^{commit}")" \
    "$patches_dir" "$series" "$out/patches" DEPS "$delegate_header"
  local header_change
  header_change="$(git diff --numstat "refs/tags/$version" "refs/tags/$target" -- "$delegate_header" |
    awk '{printf "+%s −%s", $1, $2}')"

  local dep name url variable old new
  for dep in "devtools-frontend|DevTools frontend|$frontend_url|devtools_frontend_revision" \
    "ffmpeg|FFmpeg|$ffmpeg_url|ffmpeg_revision"; do
    IFS='|' read -r dep name url variable <<< "$dep"
    old="$(deps_pinned_commit "$variable" "$work/src")"
    new="$(deps_pinned_commit "$variable" "$work/src" "refs/tags/$target")"
    [[ -n "$old" && -n "$new" ]] || die "Chromium's DEPS pins no $name"
    log "Checking the $name series"
    scratch_repo "$dep" "$url"
    GIT_NO_LAZY_FETCH=0 retry git fetch --quiet --depth=1 --filter=blob:none --no-tags origin "$old" "$new" ||
      die "could not fetch $name"
    check_series "$name" "$old" "$new" "$patches_dir/$dep" "$series/$dep" "$out/patches/$dep"
  done

  local applies=true
  if cut -f4 "$out/results.tsv" | grep -qx review; then
    applies=false
    rm -rf "$out/patches"
  fi
  printf 'target=%s\napplies=%s\n' "$target" "$applies" > "$out/result.env"
  report "$target" "$header_change" > "$out/report.md"
  rm -f "$out/results.tsv" "$out/pins.tsv" "$work/am.err"
  cat "$out/report.md"
  log "Report: $out/report.md"
}

case "${1:-}" in
  resolve)
    [[ $# -eq 1 ]] || { usage; exit 1; }
    resolve
    ;;
  check)
    [[ $# -eq 2 || $# -eq 3 ]] || { usage; exit 1; }
    check "$2" "${3:-}"
    ;;
  *)
    usage
    exit 1
    ;;
esac
