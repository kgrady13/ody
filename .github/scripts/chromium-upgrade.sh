#!/usr/bin/env bash
# The Chromium upgrade workflow's steps around scripts/upgrade.sh: what to check, the report, and the branch and
# draft pull request that carry it.
set -euo pipefail
# shellcheck source=../../scripts/lib/chromium.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/chromium.sh"

work="${ODY_UPGRADE_DIR:-$repo_root/.local/upgrade}"
branch=chromium-upgrade
bot_name='github-actions[bot]'
bot_email='41898282+github-actions[bot]@users.noreply.github.com'
report_begin='<!-- chromium-upgrade:report -->'
report_end='<!-- /chromium-upgrade:report -->'
version_pattern='^[0-9]+(\.[0-9]+){3}$'

# newer <version> <than>
newer() { [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" == "$1" ]]; }

summary() { printf '%s\n' "$*" >> "${GITHUB_STEP_SUMMARY:-/dev/stderr}"; }

plan() {
  cd "$repo_root"
  local key value pinned='' stable='' early='' early_percent=''
  while IFS='=' read -r key value; do
    case "$key" in
      pinned) pinned="$value" ;;
      stable) stable="$value" ;;
      early) early="$value" ;;
      early_percent) early_percent="$value" ;;
    esac
  done < <(scripts/upgrade.sh resolve)
  [[ -n "$stable" ]] || die "could not resolve Chrome Stable"

  # The branch is the workflow's to rebuild only while nobody else has committed to it.
  local head owner=bot others
  head="$(git ls-remote origin "refs/heads/$branch" | cut -f1)"
  if [[ -n "$head" ]]; then
    git fetch --quiet origin "+refs/heads/$branch:refs/remotes/origin/$branch"
    others="$(git log --format='%ae%n%ce' "HEAD..origin/$branch" | grep -vxF "$bot_email" || true)"
    [[ -z "$others" ]] || owner=maintainer
  fi

  local target='' series=''
  if [[ -n "${INPUT_VERSION:-}" ]]; then
    target="$INPUT_VERSION"
  elif [[ "$owner" == maintainer ]]; then
    target="$(git show "origin/$branch:chromium/VERSION" | tr -d '[:space:]')"
    if [[ "$target" =~ $version_pattern ]] && newer "$target" "$pinned"; then
      series="$work/branch"
      rm -rf "$series"
      mkdir -p "$series"
      git archive "origin/$branch" chromium/patches | tar -x -C "$series"
      series="$series/chromium/patches"
    else
      summary "The \`$branch\` branch is left from an earlier upgrade. Delete it to let this check open the next one."
      target=''
    fi
  elif newer "$stable" "$pinned"; then
    target="$stable"
  elif [[ -n "$early" ]] && newer "$early" "$pinned"; then
    target="$early"
  else
    summary "Chromium $pinned is Chrome Stable on Apple silicon Macs. Nothing to do."
  fi
  [[ -z "$target" || "$target" =~ $version_pattern ]] || die "invalid version: $target"

  local rollout='' title="chore: update chromium to $target"
  if [[ "$target" == "$stable" ]]; then
    rollout="Chrome Stable at full rollout on Apple silicon Macs."
    [[ -z "$early" ]] || rollout+=" $early is in early rollout, at $early_percent%."
  elif [[ "$target" == "$early" ]]; then
    rollout="In early rollout, offered to $early_percent% of Apple silicon Macs. Full Stable is $stable."
    title+=" (early rollout)"
  elif [[ -n "$target" ]] && newer "$stable" "$target"; then
    rollout="Chrome Stable has moved on to $stable."
  fi
  mkdir -p "$work"
  printf '%s' "${rollout:+$rollout$'\n'}" > "$work/rollout.md"

  local propose=false
  [[ -z "$target" || -n "${INPUT_VERSION:-}" || "${REPORT_ONLY:-false}" == true || "${GITHUB_REF:-}" != refs/heads/main ]] ||
    propose=true
  # What a check's result depends on, so an unchanged one is taken from the cache.
  key="$({ echo "$target"; git rev-parse HEAD:chromium HEAD:scripts; [[ -z "$series" ]] || git rev-parse "origin/$branch:chromium/patches"; } |
    git hash-object --stdin)"
  {
    printf 'target=%s\nseries=%s\nowner=%s\nhead=%s\n' "$target" "$series" "$owner" "$head"
    printf 'title=%s\npropose=%s\nkey=%s\n' "$title" "$propose" "$key"
  } >> "${GITHUB_OUTPUT:-/dev/stdout}"
}

body() {
  {
    printf '%s\n' "$report_begin"
    sed -n 1,2p "$work/out/report.md"
    [[ ! -s "$work/rollout.md" ]] || sed G "$work/rollout.md"
    sed 1,2d "$work/out/report.md"
    printf '%s\n' "$report_end"
  } > "$work/body.md"
  summary "$(cat "$work/body.md")"
}

propose() {
  cd "$repo_root"
  local target="${TARGET:?}" owner="${OWNER:?}" head="${HEAD_SHA:-}" title="${TITLE:?}"
  [[ "$target" =~ $version_pattern ]] || die "invalid version: $target"
  [[ -z "$head" ]] || git fetch --quiet --depth=1 origin "$head"

  if [[ "$owner" == bot ]]; then
    printf '%s\n' "$target" > chromium/VERSION
    # A series that needs review stays as it is, so scripts/build.sh stops at the first conflict as it always has.
    if grep -qx 'applies=true' "$work/out/result.env"; then
      local dir
      for dir in . devtools-frontend ffmpeg; do
        # Git keeps no directory for a series that lost its last patch.
        mkdir -p "chromium/patches/$dir"
        find "chromium/patches/$dir" -maxdepth 1 -name '*.patch' -delete
        # A series whose patches are all in the release exports nothing, and the artifact carries no empty directory.
        [[ ! -d "$work/out/patches/$dir" ]] ||
          find "$work/out/patches/$dir" -maxdepth 1 -name '[0-9][0-9][0-9][0-9]-*.patch' -exec cp {} "chromium/patches/$dir/" \;
      done
    fi
    git add --all chromium/VERSION chromium/patches
    if [[ -n "$head" && "$(git write-tree --prefix=chromium/)" == "$(git rev-parse "$head:chromium")" ]]; then
      log "$branch already holds this result"
    else
      git -c user.name="$bot_name" -c user.email="$bot_email" commit --quiet --message "chore: update chromium to $target"
      git push --quiet --force-with-lease="refs/heads/$branch:$head" origin "HEAD:refs/heads/$branch"
      head="$(git rev-parse HEAD)"
      log "pushed $branch"
    fi
  fi
  # The report is for the commit that was checked. If the branch has moved since, the next run reports on it.
  if [[ "$(git ls-remote origin "refs/heads/$branch" | cut -f1)" != "$head" ]]; then
    summary "\`$branch\` moved during the check, so the pull request keeps its last report until the next run."
    return 0
  fi

  local pr number
  pr="$(gh pr list --head "$branch" --base main --state open --json number,title,body,isCrossRepository \
    --jq '[.[] | select(.isCrossRepository | not)][0] // empty')"
  if [[ -z "$pr" ]]; then
    [[ "$owner" == bot ]] || return 0
    # A maintainer who closed the draft for this version doesn't get it back every six hours.
    if gh pr list --head "$branch" --base main --state closed --json body,mergedAt,isCrossRepository |
      jq --exit-status --arg target "$target" 'any(.[]; .mergedAt == null and (.isCrossRepository | not) and
        (.body + "\n" | contains(" → \($target)\n") or contains(" → \($target)\r\n")))' > /dev/null; then
      summary "The draft for $target was closed, so it stays closed."
      return 0
    fi
    if ! gh pr create --draft --base main --head "$branch" --title "$title" --body-file "$work/body.md" 2> "$work/pr.err"; then
      cat "$work/pr.err" >&2
      grep -q 'not permitted to create' "$work/pr.err" || exit 1
      local compare="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-odybrowser/ody}/compare/main...$branch?expand=1"
      echo "::warning::GitHub Actions may not open pull requests in this repository. Open the draft from $compare"
      summary "GitHub Actions may not open pull requests in this repository. [Open the draft]($compare) from \`$branch\`."
    fi
    return 0
  fi

  number="$(jq -r .number <<< "$pr")"
  jq -r .body <<< "$pr" > "$work/body.old"
  # Only the marked section is the workflow's; what a maintainer wrote around it stays.
  awk -v begin="$report_begin" -v end="$report_end" -v section="$work/body.md" '
    function emit(   line) { while ((getline line < section) > 0) print line; done = 1 }
    index($0, begin) { emit(); skip = 1 }
    !skip { print }
    index($0, end) { skip = 0 }
    END { if (!done) { print ""; emit() } }' "$work/body.old" > "$work/body.new"
  cmp -s "$work/body.old" "$work/body.new" || gh pr edit "$number" --body-file "$work/body.new"
  [[ "$owner" != bot || "$(jq -r .title <<< "$pr")" == "$title" ]] || gh pr edit "$number" --title "$title"
}

case "${1:-}" in
  plan | body | propose) "$1" ;;
  *) die "usage: chromium-upgrade.sh <plan|body|propose>" ;;
esac
