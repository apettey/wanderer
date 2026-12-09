#!/usr/bin/env bash
# Tests for next-version.sh. Run from anywhere: .github/scripts/test-next-version.sh
set -uo pipefail

script="$(dirname "$0")/next-version.sh"
pass=0
fail=0

# check <name> <expected "bump release version"> <stdin files> [next-version args...]
check() {
	local name="$1" expected="$2" files="$3"
	shift 3
	local out actual
	if ! out="$(printf '%s' "$files" | bash "$script" "$@" 2>&1)"; then
		actual="error"
	else
		actual="$(printf '%s\n' "$out" | sed -n 's/^bump=//p; s/^release=//p; s/^version=//p' | tr '\n' ' ' | sed 's/ $//')"
	fi
	if [ "$actual" = "$expected" ]; then
		pass=$((pass + 1))
		printf 'ok    %-58s %s\n' "$name" "$actual"
	else
		fail=$((fail + 1))
		printf 'FAIL  %-58s expected [%s] got [%s]\n' "$name" "$expected" "$actual"
		printf '%s\n' "$out" | sed 's/^/        /'
	fi
}

code=$'lib/wanderer_app/fork/admins.ex\nconfig/runtime.exs\n'
docs=$'docs/fork/RELEASING.md\nchanges/2026-12-09-x/README.md\nchanges/2026-12-09-x/after.png\nAGENTS.md\n.claude/settings.json\n'

# First release
check "first release, code change"               "patch true 1.0.0"  "$code"
check "first release, label major"               "major true 1.0.0"  "$code" -l "semver:major"
check "first release, docs only"                 "skip false "       "$docs"

# File rules
check "code change -> patch"                     "patch true 1.4.3"  "$code"    -t fork-v1.4.2
check "docs only -> skip"                        "skip false 1.4.2"  "$docs"    -t fork-v1.4.2
check "docs + one code file -> patch"            "patch true 1.4.3"  "${docs}mix.exs"$'\n' -t fork-v1.4.2
check "blog post under priv/ -> patch"           "patch true 1.4.3"  $'priv/posts/2026/12-09-x.md\n' -t fork-v1.4.2
check "CHANGELOG.md -> skip"                     "skip false 1.4.2"  $'CHANGELOG.md\n' -t fork-v1.4.2
check "CRLF and no trailing newline"             "skip false 1.4.2"  $'README.md\r\nchanges/a/README.md' -t fork-v1.4.2
check "no files reported -> patch"               "patch true 1.4.3"  ""         -t fork-v1.4.2

# Labels
check "label minor beats code"                   "minor true 1.5.0"  "$code"    -t fork-v1.4.2 -l "semver:minor"
check "label patch beats docs-only skip"         "patch true 1.4.3"  "$docs"    -t fork-v1.4.2 -l "semver:patch"
check "label major"                              "major true 2.0.0"  "$code"    -t fork-v1.4.2 -l "bug,semver:major"
check "several labels, highest wins"             "major true 2.0.0"  "$code"    -t fork-v1.4.2 -l "semver:patch,semver:major,semver:minor"
check "skip label beats everything"              "skip false 1.4.2"  "$code"    -t fork-v1.4.2 -l "semver:major,semver:skip"
check "newline-separated labels with spaces"     "minor true 1.5.0"  "$code"    -t fork-v1.4.2 -l $' enhancement \n semver:minor '
check "unrelated labels ignored"                 "patch true 1.4.3"  "$code"    -t fork-v1.4.2 -l "semver,semver:huge,minor"

# Direct push / forced
check "direct push -> patch"                     "patch true 1.4.3"  "$docs"    -t fork-v1.4.2 -d
check "direct push, first release"               "patch true 1.0.0"  ""         -d
check "forced major (manual run)"                "major true 2.0.0"  ""         -t fork-v1.4.2 -b major
check "forced minor resets patch"                "minor true 1.5.0"  ""         -t fork-v1.4.9 -b minor
check "forced skip"                              "skip false 1.4.2"  ""         -t fork-v1.4.2 -b skip
check "double-digit components"                  "patch true 10.20.31" "$code"  -t fork-v10.20.30
check "plain v tag accepted"                     "patch true 1.4.3"  "$code"    -t v1.4.2

# Invalid input
check "invalid forced bump"                      "error"             ""         -t fork-v1.4.2 -b huge
check "invalid tag"                              "error"             "$code"    -t fork-v1.4
check "pre-release tag rejected"                 "error"             "$code"    -t fork-v1.4.2-rc1

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
