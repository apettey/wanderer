# Fork process and Docker Hub publishing

**Date:** 2026-12-09

## Description

Adopts the working rules of apettey/tripwire for this fork (change log, opt-in settings, fork-owned
files, review loop, automatic releases) and publishes our own image, `petdog/wanderer`, on every merge
to `main`.

## Settings

None, because this only adds docs and CI. The publish workflow needs the `DOCKERHUB_USERNAME` /
`DOCKERHUB_TOKEN` repository secrets ([docs/fork/RELEASING.md](../../docs/fork/RELEASING.md#one-time-setup)).

## Change

- `AGENTS.md` (rules), `CLAUDE.md` (points at it), `changes/` (this log), `docs/fork/`.
- `.github/workflows/fork-docker-publish.yml`: version from `.github/scripts/next-version.sh`
  (ported from tripwire; tags `fork-vX.Y.Z` so they never collide with upstream's `vX.Y.Z`), image
  `petdog/wanderer` with `X.Y.Z`, `X.Y`, `X`, `latest`, `upstream-<mix.exs version>`, `sha-<commit>`
  tags, then the tag and GitHub Release.
- `.github/workflows/fork-ci.yml`: actionlint (fork workflows), shellcheck, version-calculation tests.
- No upstream files touched. Upstream's own release workflows should be disabled on the fork (see
  RELEASING.md), not edited.
