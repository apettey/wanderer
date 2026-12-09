# Revert upstream's automatic v1.105.1 release commit

**Date:** 2026-12-09

## Description

Upstream's `build.yml` ran once on the fork before it was disabled and committed `chore: release version
v1.105.1` to `main`, bumping `mix.exs` to a version upstream never released. This reverts it so `mix.exs`
matches upstream again and the next upstream sync doesn't conflict.

## Settings

None, because this is a fix.

## Change

`mix.exs` `@version` back to `1.105.0`; the empty v1.105.1 entry removed from `CHANGELOG.md` (both
upstream files, restored to upstream's content). `docs/fork/RELEASING.md`: disable upstream's workflows
before anything is merged, and how to clean up if `build.yml` already ran.

The same run pushed tag `v1.105.1` and a draft GitHub Release; they are deleted by the owner by hand
(`git push origin :refs/tags/v1.105.1`, `gh release delete v1.105.1`). Its second commit, `chore: [skip ci]`
(86b21538), is empty and stays in history.
