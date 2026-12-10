# Releasing the fork

The fork publishes its own image, `petdog/wanderer` on Docker Hub, from
[.github/workflows/fork-docker-publish.yml](../../.github/workflows/fork-docker-publish.yml). The process
is the same as apettey/tripwire's.

## Checks

Every PR runs upstream's `test.yml` (the Elixir test suite) and
[fork-ci.yml](../../.github/workflows/fork-ci.yml) (actionlint on the fork workflows, shellcheck, and
the version-calculation tests). [fork-tests.yml](../../.github/workflows/fork-tests.yml) runs the Elixir
suite again without upstream's coverage gate, as a check that can be required on `main`. PRs do not
build the Docker image; the publish workflow only writes the version that merging would release into its
job summary.

Upstream Wanderer is merged in by a daily workflow that can merge clean syncs itself; each merged sync
is a patch (or minor) release like any other merge. See [UPSTREAM-SYNC.md](UPSTREAM-SYNC.md). Releases
reach production only when apettey/eve-infrastructure's pinned image digest is bumped.

## Every merge to `main` is a release

The publish workflow computes the next [SemVer](https://semver.org) version, builds and pushes the
image, tags the commit `fork-vX.Y.Z` and creates a GitHub Release with notes generated from the merged
PRs. The first release is `fork-v1.0.0`. The `fork-` prefix keeps our tags apart from upstream's
`vX.Y.Z` tags (upstream's version is in `mix.exs` and goes into the `upstream-<version>` image tag).

### Which part of the version goes up

Decided per merged PR by [.github/scripts/next-version.sh](../../.github/scripts/next-version.sh)
(tests: `bash .github/scripts/test-next-version.sh`):

1. A `semver:*` label on the PR wins: `semver:major`, `semver:minor`, `semver:patch`, or `semver:skip`
   (no release). With several, `skip` beats everything, otherwise the biggest bump.
2. Otherwise, a PR that only touches docs (`docs/`, `changes/`, `.claude/`, `*.md` incl.
   `AGENTS.md`) is **skipped**: no tag, no image. Markdown that ships in the image is not docs:
   `priv/**` (blog posts) and `CHANGELOG.md` (the /changelog page).
3. Anything else, including pushes to `main` without a PR, is a **patch**. Label new features
   `semver:minor`.

If several merges land before a run gets to them (runs on `main` are queued one at a time), the next
run covers every commit since the last tag and applies the biggest bump among them. A run on a commit
that is already tagged reuses that version (safe to re-run).

### Image tags

| Event | Tags pushed to `petdog/wanderer` |
| --- | --- |
| Release (merge to `main` or manual run) | `X.Y.Z`, `X.Y`, `X`, `latest`, `upstream-<mix.exs version>` (e.g. `upstream-1.105.0`), `sha-<commit>` |
| Docs-only merge / `semver:skip` | nothing (the image is still built as a check) |
| Pull request | nothing (not built) |

Images are `linux/amd64` only (upstream also builds arm64; add it back with native arm runners if
needed).

### Manual release

Actions > Fork Docker image > Run workflow on `main`, pick `patch`, `minor` or `major`.

## One-time setup

1. **Enable Actions** on the fork (GitHub turns them off on new forks): Actions tab > "I understand my
   workflows, go ahead and enable them".
2. **Repository secrets** (Settings > Secrets and variables > Actions):
   - `DOCKERHUB_USERNAME`: `petdog`
   - `DOCKERHUB_TOKEN`: a Docker Hub access token with Read & Write scope (Docker Hub > Account
     settings > Personal access tokens)
3. **Turn off upstream's release workflows**, which push to `wandererltd/community-edition`, commit
   version bumps and SSH-deploy upstream's servers. Do this straight after enabling Actions, before
   anything is merged: `build.yml` needs no secrets to commit a `chore: release version vX.Y.Z` bump of
   `mix.exs` and `CHANGELOG.md` to `main` and push an upstream-style `vX.Y.Z` tag and draft release.
   If that happens, revert the commit and delete the tag and draft release.
   Disable them with:
   ```bash
   gh workflow disable build.yml -R apettey/wanderer
   gh workflow disable build-develop.yml -R apettey/wanderer
   gh workflow disable advanced-test.yml -R apettey/wanderer
   gh workflow disable release_actions.yml -R apettey/wanderer
   gh workflow disable flaky-test-detection.yml -R apettey/wanderer
   ```
   Keep `test.yml` and `pr-comment.yml` (the test suite and its PR comment).
4. **Labels**:
   ```bash
   gh label create semver:major --repo apettey/wanderer --color B60205 --description "Release a new major version (breaking change)"
   gh label create semver:minor --repo apettey/wanderer --color 0E8A16 --description "Release a new minor version (new feature)"
   gh label create semver:patch --repo apettey/wanderer --color 1D76DB --description "Release a new patch version (fix)"
   gh label create semver:skip  --repo apettey/wanderer --color CCCCCC --description "Don't release this change"
   ```

Releases are tagged by `github-actions[bot]`; tag protection rules (if any) must allow it.
