#!/usr/bin/env bash
# Tests for upstream-sync.sh: builds a tiny "upstream" repo and a "fork" (bare origin + working
# clone) in a temp dir and runs the script against them, with a fake `gh` that logs its calls.
# Run: bash .github/scripts/test-upstream-sync.sh
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
script="$here/upstream-sync.sh"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; }
check() {  # name, then a command that must succeed
  local name=$1; shift
  if "$@" > /dev/null 2>&1; then ok "$name"; else bad "$name"; fi
}

export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_NOSYSTEM=1 HOME="$root/home"
mkdir -p "$HOME"
git config --global init.defaultBranch main
git config --global core.autocrlf false

# Fake gh: logs every call to $GH_LOG and answers the few queries the script makes
mkdir -p "$root/bin"
cat > "$root/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "$GH_LOG"
case "$1 $2" in
  "issue list") printf '%s' "${FAKE_ISSUE:-}" ;;
  "pr list") printf '%s' "${FAKE_OPEN_PRS:-}" ;;
  "pr create") echo "https://github.com/test/fork/pull/7" ;;
  "pr merge") [ "${FAKE_MERGE_FAILS:-}" != true ] ;;
  "issue create") echo "https://github.com/test/fork/issues/9" ;;
  "api repos/test/fork")
    case "$*" in
      *has_issues*) echo "${FAKE_HAS_ISSUES:-true}" ;;
      *) echo "${FAKE_ALLOW_AUTOMERGE:-true}" ;;
    esac ;;
  "api repos/test/fork/branches/main") printf '%s' "${FAKE_REQUIRED-Workflows and scripts
Elixir tests}" ;;
  "api repos/test/fork/rules/branches/main") ;;
esac
EOF
chmod +x "$root/bin/gh"
export PATH="$root/bin:$PATH"

# Fresh fixture for each case: $up (upstream), $origin (bare fork), $work (fork checkout)
setup() {
  local d="$root/$1"
  up="$d/up" origin="$d/origin.git" work="$d/work"
  mkdir -p "$d"
  export GH_LOG="$d/gh.log"
  : > "$GH_LOG"
  git init -q "$up"
  (
    cd "$up"
    mkdir -p lib .github/workflows
    printf 'defmodule App.MixProject do\n  @version "1.0.0"\nend\n' > mix.exs
    printf 'a1\na2\na3\n' > lib/a.ex
    printf 'b1\nb2\nb3\nb4\nb5\nb6\nb7\nb8\n' > lib/b.ex
    echo "on: push" > .github/workflows/test.yml
    git add -A && git commit -qm "upstream: initial"
  )
  git clone -q --bare "$up" "$origin"
  git clone -q "$origin" "$work"
  (
    cd "$work"
    mkdir -p changes lib/fork
    printf '# Change log\n\n| Date | Feature | Summary |\n| --- | --- | --- |\n| 2026-01-01 | [Old](old/README.md) | old |\n' > changes/README.md
    echo "fork" > lib/fork/f.ex
    sed -i 's/^b2$/b2 fork/' lib/b.ex
    git add -A && git commit -qm "fork: changes"
    git push -q origin main
  )
}

upstream_commit() {  # message, then a shell snippet run in $up
  (cd "$up" && eval "$2" && git add -A && git commit -qm "$1")
}

run_sync() {  # extra VAR=value settings; prints the key=value results
  (cd "$work" && env UPSTREAM_URL="$up" UPSTREAM_REPO=test/upstream REPO=test/fork \
    SYNC_DATE=2026-01-02 DRY_RUN=false AUTOMERGE=true "$@" bash "$script" 2> "$root/stderr")
}

get() { sed -n "s/^$1=//p" <<< "$out"; }
logged() { grep -qF -- "$1" "$GH_LOG"; }
not_logged() { ! grep -qF -- "$1" "$GH_LOG"; }

echo "--- up to date"
setup uptodate
out=$(run_sync)
check "result up-to-date" test "$(get result)" = up-to-date
check "no PR opened" not_logged "pr create"

echo "--- clean merge, auto-merge"
setup clean
upstream_commit "upstream: change a (#123)" "sed -i 's/^a2$/a2 up/' lib/a.ex"
(cd "$up" && git tag v9.9.9)
up7=$(git -C "$up" rev-parse --short=7 HEAD)
head_before=$(git -C "$work" rev-parse HEAD)
out=$(run_sync)
branch="sync/upstream-2026-01-02-$up7"
check "result clean" test "$(get result)" = clean
check "not held" test "$(get hold)" = false
check "patch label" test "$(get semver)" = semver:patch
check "branch pushed" git -C "$origin" rev-parse --verify "refs/heads/$branch"
check "merge commit has upstream as 2nd parent" \
  test "$(git -C "$origin" rev-parse "$branch~1^2")" = "$(git -C "$up" rev-parse HEAD)"
check "change-log entry" git -C "$origin" cat-file -e "$branch:changes/2026-01-02-upstream-sync/README.md"
check "change-log row after the header" bash -c \
  "git -C '$origin' show '$branch:changes/README.md' | sed -n 5p | grep -qF 'Upstream sync \`$up7\`'"
check "old row kept" bash -c "git -C '$origin' show '$branch:changes/README.md' | sed -n 6p | grep -qF Old"
check "main untouched" test "$(git -C "$origin" rev-parse main)" = "$head_before"
check "no upstream tag pushed" bash -c "! git -C '$origin' rev-parse --verify -q refs/tags/v9.9.9"
check "no upstream tag fetched" bash -c "! git -C '$work' rev-parse --verify -q refs/tags/v9.9.9"
check "work checkout untouched" test "$(git -C "$work" rev-parse HEAD)" = "$head_before"
check "temporary worktree removed" test "$(git -C "$work" worktree list | wc -l)" -eq 1
check "PR opened with labels" logged "--label sync:upstream,semver:patch"
check "PR title" logged "--title Sync upstream Wanderer 2026-01-02 ($up7)"
check "auto-merge with merge commit" logged "pr merge 7 -R test/fork --auto --merge"

echo "--- dry run"
setup dry
upstream_commit "upstream: change a" "sed -i 's/^a2$/a2 up/' lib/a.ex"
out=$(run_sync DRY_RUN=true)
check "result clean" test "$(get result)" = clean
check "nothing pushed" bash -c "test \"\$(git -C '$origin' branch --list 'sync/*')\" = ''"
check "no gh calls" test ! -s "$GH_LOG"

echo "--- auto-merge off"
setup off
upstream_commit "upstream: change a" "sed -i 's/^a2$/a2 up/' lib/a.ex"
out=$(run_sync AUTOMERGE=false)
check "PR opened" logged "pr create"
check "no auto-merge" not_logged "pr merge"
check "not labelled for review" not_logged "semver:patch,sync:needs-review"

echo "--- upstream changes .github/"
setup github
upstream_commit "upstream: ci" "echo 'on: pull_request' > .github/workflows/test.yml"
out=$(run_sync)
check "held" test "$(get hold)" = true
check "needs-review label" logged "sync:upstream,semver:patch,sync:needs-review"
check "no auto-merge" not_logged "pr merge"

echo "--- upstream changes a file the fork changed (no conflict)"
setup overlap
upstream_commit "upstream: change b" "sed -i 's/^b7$/b7 up/' lib/b.ex"
out=$(run_sync)
check "result clean" test "$(get result)" = clean
check "held" test "$(get hold)" = true
check "no auto-merge" not_logged "pr merge"

echo "--- required checks not set up"
setup nogate
upstream_commit "upstream: change a" "sed -i 's/^a2$/a2 up/' lib/a.ex"
out=$(run_sync FAKE_REQUIRED="Workflows and scripts")
check "no auto-merge" not_logged "pr merge"
check "needs-review label" logged "sync:needs-review"
setup noallow
upstream_commit "upstream: change a" "sed -i 's/^a2$/a2 up/' lib/a.ex"
out=$(run_sync FAKE_ALLOW_AUTOMERGE=false)
check "auto-merge not allowed: no auto-merge" not_logged "pr merge"
setup mergefails
upstream_commit "upstream: change a" "sed -i 's/^a2$/a2 up/' lib/a.ex"
out=$(run_sync FAKE_ALLOW_AUTOMERGE=null FAKE_MERGE_FAILS=true)
check "auto-merge tried" logged "pr merge 7"
check "failed auto-merge: labelled for review" logged "pr edit 7 -R test/fork --add-label sync:needs-review"

echo "--- upstream minor version bump"
setup minor
upstream_commit "upstream: 1.1.0" "sed -i 's/1.0.0/1.1.0/' mix.exs"
out=$(run_sync)
check "minor label" test "$(get semver)" = semver:minor

echo "--- conflict"
setup conflict
upstream_commit "upstream: change b2" "sed -i 's/^b2$/b2 upstream/' lib/b.ex"
out=$(run_sync)
check "result conflict" test "$(get result)" = conflict
check "conflicting files" test "$(get conflicts)" = lib/b.ex
check "nothing pushed" bash -c "test \"\$(git -C '$origin' branch --list 'sync/*')\" = ''"
check "issue opened" logged "issue create -R test/fork --title Upstream sync needs a hand"
check "no PR" not_logged "pr create"
setup conflict2
upstream_commit "upstream: change b2" "sed -i 's/^b2$/b2 upstream/' lib/b.ex"
out=$(run_sync FAKE_ISSUE=4)
check "open issue updated" logged "issue edit 4"
check "no second issue" not_logged "issue create"

setup noissues
upstream_commit "upstream: change b2" "sed -i 's/^b2$/b2 upstream/' lib/b.ex"
if run_sync FAKE_HAS_ISSUES=false > /dev/null; then bad "issues off: conflict fails the run"; else ok "issues off: conflict fails the run"; fi
check "issues off: no issue calls" not_logged "gh issue"
setup noissues-clean
upstream_commit "upstream: change a" "sed -i 's/^a2$/a2 up/' lib/a.ex"
out=$(run_sync FAKE_HAS_ISSUES=false)
check "issues off: clean sync still opens its PR" logged "pr create"
check "issues off: no issue calls (clean)" not_logged "gh issue"

echo "--- earlier PRs and issues"
setup open
upstream_commit "upstream: change a" "sed -i 's/^a2$/a2 up/' lib/a.ex"
up7=$(git -C "$up" rev-parse --short=7 HEAD)
out=$(run_sync FAKE_OPEN_PRS="5 sync/upstream-2026-01-01-$up7")
check "same upstream already open" test "$(get result)" = already-open
check "no new PR" not_logged "pr create"
setup supersede
upstream_commit "upstream: change a" "sed -i 's/^a2$/a2 up/' lib/a.ex"
out=$(run_sync SYNC_DATE=2026-01-01)
first=$(get branch)
upstream_commit "upstream: change a3" "sed -i 's/^a3$/a3 up/' lib/a.ex"
out=$(run_sync FAKE_OPEN_PRS="5 $first" FAKE_ISSUE=4)
check "older sync PR closed" logged "pr close 5"
check "conflict issue closed" logged "issue close 4"

setup touched
upstream_commit "upstream: change a" "sed -i 's/^a2$/a2 up/' lib/a.ex"
out=$(run_sync SYNC_DATE=2026-01-01)
first=$(get branch)
(cd "$work" && git fetch -q origin "$first" && git switch -q -c fix FETCH_HEAD \
  && echo fix > lib/fork/fix.ex && git add -A && git commit -qm "fix tests" && git push -q origin "HEAD:$first")
upstream_commit "upstream: change a3" "sed -i 's/^a3$/a3 up/' lib/a.ex"
out=$(run_sync FAKE_OPEN_PRS="5 $first")
check "sync PR a person pushed to stays open" not_logged "pr close 5"
check "new PR mentions it" logged "pr comment 7"

setup resolved
out=$(run_sync FAKE_ISSUE=4)
check "up to date closes conflict issue" logged "issue close 4"

setup handsynced
upstream_commit "upstream: change a" "sed -i 's/^a2$/a2 up/' lib/a.ex"
out=$(run_sync SYNC_DATE=2026-01-01)
first=$(get branch)
(cd "$work" && git fetch -q origin main && git switch -q -C main origin/main   && git fetch -q --no-tags "$up" main && git merge -q --no-ff --no-edit FETCH_HEAD && git push -q origin main)
out=$(run_sync FAKE_OPEN_PRS="5 $first")
check "hand-synced: result up-to-date" test "$(get result)" = up-to-date
check "hand-synced: stale sync PR closed" logged "pr close 5"

echo "--- same-day re-run"
setup rerun
upstream_commit "upstream: change a" "sed -i 's/^a2$/a2 up/' lib/a.ex"
up7=$(git -C "$up" rev-parse --short=7 HEAD)
out=$(run_sync)
out=$(run_sync)
check "second branch gets a new name" test "$(get branch)" = "sync/upstream-2026-01-02-2-$up7"
check "second branch pushed" git -C "$origin" rev-parse --verify "refs/heads/sync/upstream-2026-01-02-2-$up7"

echo "--- renames"
setup rename
upstream_commit "upstream: rename b" "git mv lib/b.ex lib/c.ex"
out=$(run_sync)
check "upstream renames a fork-changed file: held" test "$(get hold)" = true
check "change-log entry names it" bash -c \
  "git -C '$origin' show '$(get branch):changes/2026-01-02-upstream-sync/README.md' | grep -qF '\`lib/b.ex\`'"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
