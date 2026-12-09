# Daily upstream sync

**Date:** 2026-12-09

## Description

A scheduled workflow merges upstream Wanderer's `main` into a sync PR every day, and merges it itself
when the merge is clean, safe and passes the required checks. Conflicts open an issue for a hand sync.
A new `Elixir tests` check runs the test suite without upstream's coverage gate, so it can be required.

## Settings

- Needs a token set by the owner: secret `FORK_SYNC_TOKEN` (fine-grained PAT) or variable
  `FORK_SYNC_APP_ID` + secret `FORK_SYNC_APP_PRIVATE_KEY` (GitHub App). Without one the workflow only
  does dry runs.
- Auto-merge is off unless the repository variable `FORK_UPSTREAM_AUTOMERGE` is `true`, "Allow
  auto-merge" is on, and `main` requires the checks `Workflows and scripts` and `Elixir tests`.
- Conflict issues need Issues turned on in the repository settings; otherwise a conflict fails the run.
- Disable `fork-upstream-sync.yml` to stop it. Details: [docs/fork/UPSTREAM-SYNC.md](../../docs/fork/UPSTREAM-SYNC.md).

## Change

- New: `.github/workflows/fork-upstream-sync.yml`, `.github/scripts/upstream-sync.sh` (+
  `test-upstream-sync.sh`, run by Fork CI), `.github/workflows/fork-tests.yml`,
  `docs/fork/UPSTREAM-SYNC.md`.
- Sync PRs are held for a person (`sync:needs-review`, no auto-merge) when upstream changes anything
  under `.github/` or a file the fork changed too.
- AGENTS.md: clean automated syncs that pass the required checks are exempt from the review loop.
- Security: with auto-merge on, upstream's code reaches `main` and `petdog/wanderer:latest` without a
  person looking at it. Production is not deployed by it: eve-infrastructure pins the image by digest.
- No upstream files touched.
