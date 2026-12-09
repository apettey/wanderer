#!/usr/bin/env bash
# Fork: merge upstream Wanderer's main into a sync branch and open a PR for it.
# Run daily by .github/workflows/fork-upstream-sync.yml; the flow is in docs/fork/UPSTREAM-SYNC.md.
#
#   up to date  main already contains upstream/main: nothing to do (closes a stale conflict issue)
#   conflict    the merge is aborted, nothing is pushed; an issue lists the conflicting files
#   clean       branch sync/upstream-<date>-<sha> = main + a merge commit + a change-log entry,
#               pushed with a PR. Auto-merge (merge commit) is enabled when AUTOMERGE=true, nothing
#               holds it for review, and main's required checks include GATE_CHECKS.
#
# The merge happens in a temporary worktree, so running this locally leaves your checkout alone.
# DRY_RUN=true does everything locally and only prints what it would push, open or merge: no
# pushes, no GitHub API calls. Upstream tags are never fetched or pushed (--no-tags).
#
# The last lines on stdout are key=value results (result, branch, upstream, hold, ...), also
# written to $GITHUB_OUTPUT when it is set. Messages go to stderr.
set -euo pipefail
export LC_ALL=C  # stable sort/comm order

UPSTREAM_URL=${UPSTREAM_URL:-https://github.com/wanderer-industries/wanderer.git}
UPSTREAM_REPO=${UPSTREAM_REPO:-wanderer-industries/wanderer}  # for links only
UPSTREAM_BRANCH=${UPSTREAM_BRANCH:-main}
REMOTE=${REMOTE:-origin}
BASE_BRANCH=${BASE_BRANCH:-main}
REPO=${REPO:-${GITHUB_REPOSITORY:-}}                           # owner/name of this fork
DRY_RUN=${DRY_RUN:-false}
AUTOMERGE=${AUTOMERGE:-false}
GATE_CHECKS=${GATE_CHECKS:-Workflows and scripts,Elixir tests}  # comma-separated check names
SYNC_DATE=${SYNC_DATE:-$(date -u +%F)}
GIT_NAME=${GIT_NAME:-github-actions[bot]}
GIT_EMAIL=${GIT_EMAIL:-41898282+github-actions[bot]@users.noreply.github.com}

LABEL_SYNC=sync:upstream
LABEL_REVIEW=sync:needs-review
LABEL_CONFLICT=sync:conflict
ISSUE_TITLE="Upstream sync needs a hand"
UPSTREAM_REF=refs/remotes/upstream-sync/$UPSTREAM_BRANCH
MAX_LISTED=300  # upstream commits listed in a PR or issue body

log() { echo "upstream-sync: $*" >&2; }
die() { log "error: $*"; exit 1; }
summary() { if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then echo "$*" >> "$GITHUB_STEP_SUMMARY"; fi; }
dry() { [ "$DRY_RUN" = true ]; }

RESULTS=()
result() {
  RESULTS+=("$1=$2")
  if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "$1=$2" >> "$GITHUB_OUTPUT"; fi
}
finish() { printf '%s\n' "${RESULTS[@]}"; }

[ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || die "run inside a git checkout"
if ! dry; then
  [ -n "$REPO" ] || die "REPO (owner/name) is not set"
  command -v gh > /dev/null || die "gh is required"
fi

# --- Fetch ----------------------------------------------------------------------------------
# Upstream is public: fetch it without the checkout's credentials, and without tags
git -c http.https://github.com/.extraheader= fetch --quiet --no-tags "$UPSTREAM_URL" \
  "+refs/heads/$UPSTREAM_BRANCH:$UPSTREAM_REF"
git fetch --quiet --no-tags "$REMOTE" "+refs/heads/$BASE_BRANCH:refs/remotes/$REMOTE/$BASE_BRANCH"

base=$(git rev-parse "refs/remotes/$REMOTE/$BASE_BRANCH")
up=$(git rev-parse "$UPSTREAM_REF")
up7=${up:0:7}
result upstream "$up"

# --- Open issues and PRs from earlier runs (read-only) --------------------------------------
issue_number=""
open_sync_prs=""  # "number branch" lines
issues_on=true
if ! dry; then
  # With issues turned off there is no conflict issue: a conflict fails the run instead
  if [ "$(gh api "repos/$REPO" --jq '.has_issues')" != true ]; then
    issues_on=false
    log "issues are turned off in $REPO: a conflict will fail the run instead of opening an issue"
  fi
  if [ "$issues_on" = true ]; then
    issue_number=$(gh issue list -R "$REPO" --state open --label "$LABEL_CONFLICT" --json number,title \
      --jq "[.[] | select(.title == \"$ISSUE_TITLE\")][0].number // empty")
  fi
  open_sync_prs=$(gh pr list -R "$REPO" --state open --base "$BASE_BRANCH" --limit 50 \
    --json number,headRefName --jq '.[] | select(.headRefName | startswith("sync/upstream-")) | "\(.number) \(.headRefName)"')
fi

close_conflict_issue() {  # $1: why
  if [ -n "$issue_number" ]; then
    if dry; then log "would close issue #$issue_number: $1"; return; fi
    gh issue close "$issue_number" -R "$REPO" --comment "$1" > /dev/null
    log "closed issue #$issue_number"
  fi
}

# Tip of a sync PR's branch, if nobody but this script has pushed to it (its last commit is the
# generated change-log commit, made by $GIT_NAME); empty otherwise
untouched_tip() {  # $1: branch
  local tip
  git fetch --quiet --no-tags "$REMOTE" "+refs/heads/$1:refs/upstream-sync/pr" 2> /dev/null || return 0
  tip=$(git rev-parse refs/upstream-sync/pr)
  case "$(git log -1 --format='%an|%s' "$tip")" in
    "$GIT_NAME|Change log: upstream sync "*) echo "$tip" ;;
  esac
}

# Close open sync PRs that only this script touched and that $1 makes redundant:
# "all" (a newer sync PR $2 replaces them) or "merged" (main already contains their upstream)
kept_prs=()
close_stale_prs() {
  local num head tip why
  while read -r num head; do
    [ -n "${num:-}" ] || continue
    [ "$num" != "${2:-}" ] || continue
    tip=$(untouched_tip "$head")
    if [ -z "$tip" ]; then
      kept_prs+=("#$num (\`$head\`, changed by a person)")
      log "left PR #$num open: someone pushed to $head"
      continue
    fi
    if [ "$1" = merged ]; then
      git merge-base --is-ancestor "$tip^^2" "$base" || continue
      why="\`$BASE_BRANCH\` already contains this upstream commit."
    else
      why="Superseded by #$2, which merges a newer upstream."
    fi
    gh pr close "$num" -R "$REPO" --comment "$why The branch \`$head\` is kept." > /dev/null
    log "closed sync PR #$num"
  done <<< "$open_sync_prs"
}

if git merge-base --is-ancestor "$up" "$base"; then
  log "$BASE_BRANCH already contains upstream $up7: nothing to do"
  result result up-to-date
  summary "Upstream sync: \`$BASE_BRANCH\` already contains upstream \`$up7\`. Nothing to do."
  close_conflict_issue "\`$BASE_BRANCH\` now contains upstream \`$up7\`, so this is resolved."
  if ! dry; then close_stale_prs merged; fi
  finish
  exit 0
fi

while read -r num head; do
  if [ -n "${num:-}" ] && [ "${head##*-}" = "$up7" ]; then
    log "PR #$num ($head) already syncs upstream $up7: nothing to do"
    result result already-open
    result pr "$num"
    summary "Upstream sync: PR #$num already syncs upstream \`$up7\`."
    finish
    exit 0
  fi
done <<< "$open_sync_prs"

mb=$(git merge-base "$base" "$up") || die "$BASE_BRANCH and upstream have no common history"
count=$(git rev-list --count --no-merges "$mb..$up")
range="${mb:0:7}..$up7"
compare="https://github.com/$UPSTREAM_REPO/compare/$mb...$up"
result range "$range"
log "upstream $range: $count commits (merge base ${mb:0:7})"

# Upstream commits as a code block: no autolinked #123 or @name pointing at this fork or pinging
# anyone, and no cross-references created in upstream's PRs
commit_block() {
  echo '```'
  git log --no-merges --format='%h %s (%an)' "$mb..$up" | head -n "$MAX_LISTED"
  if [ "$count" -gt "$MAX_LISTED" ]; then echo "... and $((count - MAX_LISTED)) more"; fi
  echo '```'
}

# --- Merge in a throwaway worktree ----------------------------------------------------------
wt=$(mktemp -d "${TMPDIR:-/tmp}/upstream-sync.XXXXXX")
body_file=$(mktemp "${TMPDIR:-/tmp}/upstream-sync-body.XXXXXX")
cleanup() { git worktree remove --force "$wt" > /dev/null 2>&1 || true; rm -rf "$wt" "$body_file"; }
trap cleanup EXIT
git worktree add --quiet --detach "$wt" "$base"
g() {
  GIT_AUTHOR_NAME=$GIT_NAME GIT_AUTHOR_EMAIL=$GIT_EMAIL GIT_COMMITTER_NAME=$GIT_NAME     GIT_COMMITTER_EMAIL=$GIT_EMAIL git -C "$wt" "$@"
}

if ! g merge --no-ff --no-edit -m "Sync upstream Wanderer $SYNC_DATE ($up7)" "$up" > /dev/null 2>&1; then
  conflicts=$(g diff --name-only --diff-filter=U)
  g merge --abort || true
  [ -n "$conflicts" ] || die "merge failed without conflicting files"
  n=$(wc -l <<< "$conflicts" | tr -d ' ')
  log "merge conflicts in $n files:"$'\n'"$conflicts"
  result result conflict
  result conflicts "$(paste -sd, <<< "$conflicts")"

  body=$(cat <<EOF
The daily upstream sync could not merge upstream Wanderer \`$UPSTREAM_BRANCH\` into \`$BASE_BRANCH\`:
the merge conflicts. Nothing was pushed. Sync by hand as a "Sync upstream Wanderer ..." PR
(see \`docs/fork/UPSTREAM-SYNC.md\`); this issue closes itself once \`$BASE_BRANCH\` contains upstream.

- Upstream range: \`$range\` ($count commits), [compare]($compare)
- Checked: $SYNC_DATE

Conflicting files:

$(sed 's/^/- `/; s/$/`/' <<< "$conflicts")

Upstream commits:

$(commit_block)
EOF
)
  summary "Upstream sync: **merge conflict** in $n files (upstream \`$range\`)."
  if dry; then
    log "would open or update issue \"$ISSUE_TITLE\""
    printf '%s\n' "$body" >&2
  elif [ "$issues_on" != true ]; then
    summary ""
    summary "$body"
    finish
    echo "::error::Upstream sync conflicts in $n files. Issues are off, so the details are in the job summary. Sync by hand (docs/fork/UPSTREAM-SYNC.md)." >&2
    exit 1
  else
    gh label create "$LABEL_CONFLICT" -R "$REPO" --color B60205 \
      --description "The daily upstream sync hit a merge conflict" > /dev/null 2>&1 || true
    if [ -n "$issue_number" ]; then
      gh issue edit "$issue_number" -R "$REPO" --body "$body" > /dev/null
      gh issue comment "$issue_number" -R "$REPO" \
        --body "Still conflicting on $SYNC_DATE (upstream now at \`$up7\`, $n files). Description updated." > /dev/null
      log "updated issue #$issue_number"
    else
      url=$(gh issue create -R "$REPO" --title "$ISSUE_TITLE" --label "$LABEL_CONFLICT" --body "$body")
      issue_number=${url##*/}
      log "opened issue #$issue_number"
    fi
    result issue "$issue_number"
  fi
  finish
  exit 0
fi

# --- Clean merge: decide whether it can merge itself ----------------------------------------
# --no-renames: a renamed file counts as both its old and new path, so a file the fork changed and
# upstream renamed (or the other way round) still shows up in the overlap
upstream_files=$(git diff --no-renames --name-only "$mb" "$up" | sort -u)
fork_files=$(git diff --no-renames --name-only "$mb" "$base" | sort -u)
github_files=$(grep '^\.github/' <<< "$upstream_files" || true)
overlap=$(comm -12 <(echo "$fork_files") <(echo "$upstream_files") | sed '/^$/d')

hold_reasons=()
if [ -n "$github_files" ]; then
  hold_reasons+=("Upstream changes files under \`.github/\` (workflows can release, push or deploy on this fork):"$'\n'"$(sed 's/^/  - `/; s/$/`/' <<< "$github_files")")
fi
if [ -n "$overlap" ]; then
  hold_reasons+=("Upstream changes files the fork has changed too (merged without conflicts, but check the fork's edits still do what they should):"$'\n'"$(sed 's/^/  - `/; s/$/`/' <<< "$overlap")")
fi

# Version bump: patch, minor when upstream's own minor or major version goes up
version_of() { git show "$1:mix.exs" 2>/dev/null | sed -n 's/^ *@version "\([^"]*\)".*/\1/p' | head -n1; }
v_base=$(version_of "$base")
v_up=$(version_of "$up")
semver=semver:patch
if [ -n "$v_base" ] && [ -n "$v_up" ] && [ "${v_base%.*}" != "${v_up%.*}" ]; then semver=semver:minor; fi

# --- Change-log entry -----------------------------------------------------------------------
dir="changes/$SYNC_DATE-upstream-sync"
i=2
while [ -e "$wt/$dir" ]; do dir="changes/$SYNC_DATE-upstream-sync-$i"; i=$((i + 1)); done
mkdir -p "$wt/$dir"
cat > "$wt/$dir/README.md" <<EOF
# Upstream sync $SYNC_DATE

**Date:** $SYNC_DATE

## Description

Upstream Wanderer \`$UPSTREAM_BRANCH\` merged up to \`$up7\` ($count commits${v_up:+, upstream version $v_up}) by the
daily upstream sync ([docs/fork/UPSTREAM-SYNC.md](../../docs/fork/UPSTREAM-SYNC.md)).

## Settings

None: upstream's own changes, merged as they are.

## Change

Upstream range \`$range\`: [compare]($compare). The commit list is in the PR.
$(if [ -n "$overlap" ]; then
  echo
  echo "Upstream also changed these files the fork had changed (merged without conflicts):"
  echo
  sed 's/^/- `/; s/$/`/' <<< "$overlap"
else
  echo "Upstream changed none of the files the fork changed."
fi)
EOF
row="| $SYNC_DATE | [Upstream sync \`$up7\`](${dir#changes/}/README.md) | Upstream Wanderer \`$UPSTREAM_BRANCH\` merged up to \`$up7\` ($count commits) |"
log_file="$wt/changes/README.md"
# Insert the row after the table header (first "| --- | --- | --- |" line, CRLF tolerated)
awk -v row="$row" '
  { print; line = $0; sub(/\r$/, "", line) }
  !done && line == "| --- | --- | --- |" { print row; done = 1 }
  END { exit done ? 0 : 1 }
' "$log_file" > "$log_file.new" || die "no table header found in changes/README.md"
mv "$log_file.new" "$log_file"
g add "$dir/README.md" changes/README.md
g commit --quiet -m "Change log: upstream sync $SYNC_DATE ($up7)"

# A branch from an earlier run today (e.g. its PR was closed) is left alone: pick a new name. The
# upstream sha stays last, it identifies an open sync PR for the same upstream.
branch="sync/upstream-$SYNC_DATE-$up7"
i=2
while git ls-remote --exit-code --heads "$REMOTE" "refs/heads/$branch" > /dev/null 2>&1; do
  branch="sync/upstream-$SYNC_DATE-$i-$up7"
  i=$((i + 1))
done
title="Sync upstream Wanderer $SYNC_DATE ($up7)"
result result clean
result branch "$branch"
result semver "$semver"
if [ ${#hold_reasons[@]} -gt 0 ]; then result hold true; else result hold false; fi

# --- Push, PR, auto-merge -------------------------------------------------------------------
# Auto-merge only if the repo allows it and main's required checks include every gate check
# (with no required checks, `gh pr merge --auto` would merge at once)
gate_problem=""
check_gate() {
  local allowed required c
  # null when the token can't see the setting: then enabling auto-merge below finds out
  allowed=$(gh api "repos/$REPO" --jq '.allow_auto_merge')
  if [ "$allowed" = false ]; then
    gate_problem="auto-merge is not allowed in the repository settings"
    return
  fi
  required=$({
    gh api "repos/$REPO/branches/$BASE_BRANCH" \
      --jq '.protection.required_status_checks | ((.contexts // []) + [(.checks // [])[].context]) | .[]'
    gh api "repos/$REPO/rules/branches/$BASE_BRANCH" \
      --jq '.[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context'
  } | sort -u)
  IFS=, read -r -a gates <<< "$GATE_CHECKS"
  for c in "${gates[@]}"; do
    if ! grep -qxF "$c" <<< "$required"; then
      gate_problem="\`$c\` is not a required status check on \`$BASE_BRANCH\`"
      return
    fi
  done
}

automerge_note=""
if [ ${#hold_reasons[@]} -gt 0 ]; then
  automerge_note="**Held for review** (no auto-merge): a person checks and merges this one, with a merge commit."
elif [ "$AUTOMERGE" != true ]; then
  automerge_note="Auto-merge is off (repository variable \`FORK_UPSTREAM_AUTOMERGE\` is not \`true\`): merge by hand, with a merge commit."
elif dry; then
  automerge_note="Auto-merge: would be enabled (merge commit) if \`$BASE_BRANCH\`'s required checks include: $GATE_CHECKS."
else
  check_gate
  if [ -n "$gate_problem" ]; then
    hold_reasons+=("Auto-merge is not set up: $gate_problem (see docs/fork/UPSTREAM-SYNC.md).")
    automerge_note="**Held for review** (no auto-merge): a person checks and merges this one, with a merge commit."
  else
    automerge_note="Auto-merge is on: this merges itself (merge commit) once the required checks pass."
  fi
fi

{
  echo "Daily upstream sync ([docs/fork/UPSTREAM-SYNC.md](https://github.com/$REPO/blob/$BASE_BRANCH/docs/fork/UPSTREAM-SYNC.md)): merges upstream Wanderer \`$UPSTREAM_BRANCH\` up to \`$up7\` into \`$BASE_BRANCH\`."
  echo
  echo "- Upstream range: \`$range\` ($count commits), [compare]($compare)"
  echo "- Upstream version: \`${v_base:-?}\` → \`${v_up:-?}\` (release label \`$semver\`)"
  echo "- Change-log entry: [\`$dir/README.md\`](https://github.com/$REPO/blob/$branch/$dir/README.md)"
  echo "- Review loop (AGENTS.md section 5): not needed for a clean automated sync that passes the required checks; it applies when this is held for review or changed by hand."
  echo
  echo "$automerge_note"
  if [ ${#hold_reasons[@]} -gt 0 ]; then
    echo
    echo "Why it is held:"
    echo
    for r in "${hold_reasons[@]}"; do echo "- $r"; done
  fi
  echo
  echo "Upstream commits:"
  echo
  commit_block
  echo
  echo "Opened by \`.github/workflows/fork-upstream-sync.yml\`."
} > "$body_file"

labels="$LABEL_SYNC,$semver"
if [ ${#hold_reasons[@]} -gt 0 ]; then labels="$labels,$LABEL_REVIEW"; fi
summary "Upstream sync: clean merge of \`$range\` ($count commits) on \`$branch\`."
summary ""
summary "$automerge_note"

if dry; then
  log "dry run: would push $branch and open PR \"$title\" (labels $labels)"
  cat "$body_file" >&2
  finish
  exit 0
fi

git -C "$wt" push --quiet "$REMOTE" "HEAD:refs/heads/$branch"
gh label create "$LABEL_SYNC" -R "$REPO" --color 5319E7 \
  --description "Opened by the daily upstream sync" > /dev/null 2>&1 || true
gh label create "$LABEL_REVIEW" -R "$REPO" --color FBCA04 \
  --description "Upstream sync held for a person to review" > /dev/null 2>&1 || true
url=$(gh pr create -R "$REPO" --base "$BASE_BRANCH" --head "$branch" --title "$title" \
  --body-file "$body_file" --label "$labels")
pr=${url##*/}
log "opened PR #$pr: $url"
result pr "$pr"

if [ ${#hold_reasons[@]} -eq 0 ] && [ "$AUTOMERGE" = true ]; then
  if gh pr merge "$pr" -R "$REPO" --auto --merge; then
    log "auto-merge enabled on #$pr"
    result automerge true
  else
    log "could not enable auto-merge on #$pr: holding it for review"
    gh pr edit "$pr" -R "$REPO" --add-label "$LABEL_REVIEW" > /dev/null
    gh pr comment "$pr" -R "$REPO" --body "**Held for review**: enabling auto-merge failed (is \"Allow auto-merge\" on in the repository settings?). See the workflow run: ${RUN_URL:-the Fork upstream sync workflow}. Merge by hand, with a merge commit." > /dev/null
    result automerge false
    result hold true
  fi
else
  result automerge false
fi

# Earlier sync PRs are contained in this one: close those only this script touched (their branches
# stay). One a person pushed to stays open, and this PR says so.
close_stale_prs all "$pr"
if [ ${#kept_prs[@]} -gt 0 ]; then
  gh pr comment "$pr" -R "$REPO" --body "$(
    echo "Older sync PRs that people changed are still open; carry their fixes over or close them:"
    echo
    printf -- '- %s\n' "${kept_prs[@]}"
  )" > /dev/null
fi

close_conflict_issue "Upstream \`$up7\` merges cleanly again: #$pr."
finish
