# Upstream sync

Upstream Wanderer ([wanderer-industries/wanderer](https://github.com/wanderer-industries/wanderer),
`main`) is merged into the fork every day by
[.github/workflows/fork-upstream-sync.yml](../../.github/workflows/fork-upstream-sync.yml), which runs
[.github/scripts/upstream-sync.sh](../../.github/scripts/upstream-sync.sh) (tests:
`bash .github/scripts/test-upstream-sync.sh`, run by Fork CI).

## What a run does

Daily at 05:23 UTC, or by hand (Actions > Fork upstream sync > Run workflow; a manual run is a dry run
unless you untick it). Upstream is fetched with `--no-tags`: its `vX.Y.Z` tags are never fetched or
pushed.

| Upstream | What happens |
| --- | --- |
| Already in `main` | Nothing. An open "Upstream sync needs a hand" issue is closed, and so are open sync PRs whose upstream `main` already has (unless a person pushed to them). |
| Same commit as an open sync PR | Nothing. |
| Merge conflicts | Nothing is pushed. The issue **Upstream sync needs a hand** (label `sync:conflict`) is opened, or updated if it is open, with the conflicting files and the upstream commit range (with Issues turned off, the run fails instead and the job summary has the details). A person does that sync by hand (below). |
| Merges cleanly | Branch `sync/upstream-<date>-<upstream sha>` (`sync/upstream-<date>-2-<sha>` if that exists already) from `main`: a real merge commit of upstream, then a commit adding `changes/<date>-upstream-sync/README.md` and its row in `changes/README.md`. PR **Sync upstream Wanderer \<date\> (\<sha\>)** listing the upstream commits, labels `sync:upstream` and `semver:patch` (`semver:minor` when upstream's own minor or major version in `mix.exs` goes up). Older open sync PRs are closed as superseded (their branches are kept), except ones a person pushed to: those stay open and the new PR says so. |

A clean sync PR then either merges itself or waits for a person:

- **Auto-merge** (`gh pr merge --auto --merge`, a merge commit) is enabled only when all of these hold:
  - the repository variable `FORK_UPSTREAM_AUTOMERGE` is `true`;
  - upstream changed nothing under `.github/` (a workflow can release, push or deploy on the fork:
    upstream's `build.yml` once committed a release to our `main`, see
    [changes/2026-12-09-revert-upstream-auto-release](../../changes/2026-12-09-revert-upstream-auto-release/README.md));
  - upstream changed no file the fork changed too (every file that differs between `main` and the
    merge base with upstream, so it includes the upstream files listed in the `changes/` entries;
    a rename counts as both paths). The generated change-log entry lists these files. Git
    merged these without conflicts, but someone checks the fork's edits still do what they should;
  - `main`'s required status checks (branch protection or a ruleset) include **`Workflows and
    scripts`** and **`Elixir tests`**. With no required checks, auto-merge would merge at once.
- Otherwise the PR is labelled **`sync:needs-review`** (except when auto-merge is simply turned off) and
  says why. A person reviews it and merges it with a merge commit.

Once merged, `main` releases like any other merge: `fork-docker-publish.yml` tags `fork-vX.Y.Z`,
creates the GitHub Release and pushes `petdog/wanderer:latest` (see [RELEASING.md](RELEASING.md)).
**Production does not follow automatically**: apettey/eve-infrastructure pins the image by digest, so a
release is deployed only when someone bumps that pin there.

### Review loop

AGENTS.md section 5 asks for a review loop on every PR. A sync PR that merged cleanly, needed no
review hold and passed the required checks is exempt: it contains only upstream's commits and a
generated change-log entry. A sync PR held for review, a hand sync after a conflict, and any sync PR
someone pushed commits to go through the review loop as usual (review the merge: the conflict
resolutions and the fork's files upstream touched, not upstream's code line by line).

## Syncing by hand

When the issue says the merge conflicts:

```bash
git fetch --no-tags upstream main
git switch -c sync/manual-$(date -u +%F) origin/main
git merge --no-ff upstream/main        # resolve the conflicts, keep the fork's edits small
# add changes/<date>-upstream-sync/README.md and its row in changes/README.md
git push origin HEAD                   # never push upstream's tags
```

Open a PR "Sync upstream Wanderer \<date\>", run the review loop, merge with a merge commit. The issue
closes itself on the next run once `main` contains upstream.

## Why it needs its own token

Pull requests, pushes and merges made with the workflow's `GITHUB_TOKEN` start no other workflows:
CI would not run on the sync PR (so the required checks never pass) and `fork-docker-publish.yml` would
not release after the merge. `GITHUB_TOKEN` can also never push a commit that changes
`.github/workflows/`, which an upstream merge can. So the workflow uses a GitHub App or a fine-grained
personal access token, set by the owner. Without either it only does dry runs (and warns).

The workflow checks out with that token, so the push, the PR, the labels and the auto-merge are made as
that App or user, and the merge it triggers releases. Commits are authored by `github-actions[bot]`.

### Option A: fine-grained personal access token (simplest)

GitHub > Settings > Developer settings > Fine-grained tokens > Generate new token:

- Resource owner: `apettey`; Repository access: **Only select repositories** > `apettey/wanderer`
- Repository permissions:

  | Permission | Access | For |
  | --- | --- | --- |
  | Contents | Read and write | push the `sync/upstream-*` branch |
  | Pull requests | Read and write | open, label and close sync PRs, enable auto-merge |
  | Issues | Read and write | the conflict issue and the `sync:*` labels |
  | Workflows | Read and write | push merges that change `.github/workflows/` |
  | Metadata | Read | (always on) |

- Expiration: a fine-grained token expires (at most a year); renew it before it does, or runs fall
  back to dry runs with a warning.

Save it as the repository secret **`FORK_SYNC_TOKEN`** (Settings > Secrets and variables > Actions >
New repository secret). Sync PRs are then opened by your account (you can't approve your own PR, which
doesn't matter unless approvals are required, see below).

### Option B: GitHub App (no expiry, PRs by a bot)

Create an App (Settings > Developer settings > GitHub Apps > New): no webhook, the same repository
permissions as the table above, installed only on `apettey/wanderer`. Then set:

- repository **variable** `FORK_SYNC_APP_ID`: the App ID
- repository **secret** `FORK_SYNC_APP_PRIVATE_KEY`: a private key generated for the App (`.pem` content)

When `FORK_SYNC_APP_ID` is set the App is used and `FORK_SYNC_TOKEN` is ignored.

## Owner checklist

1. Token: `FORK_SYNC_TOKEN`, or `FORK_SYNC_APP_ID` + `FORK_SYNC_APP_PRIVATE_KEY` (above).
2. Settings > General > Features: **Issues** on (they are off now). Without issues a conflict fails
   the run (you get the failed-run email) and the details are only in the job summary.
3. Settings > General > Pull Requests: **Allow merge commits** on (it is) and **Allow auto-merge** on.
4. Protect `main` (Settings > Branches > Add branch protection rule, or Settings > Rules > Rulesets
   targeting `main`):
   - **Require status checks to pass before merging**, with the checks **`Workflows and scripts`**
     (Fork CI) and **`Elixir tests`** (Fork tests). They must have run once to be selectable: open any
     PR after this one is merged. Upstream's **`Test Suite`** can be added too: it used to fail on
     its 70% coverage threshold (`coveralls.json`), which upstream's own `main` misses as well; the
     fork lowered it to 25% (see `changes/2026-12-10-test-suite-green/`).
     `Elixir tests` runs the same suite with `mix compile --warnings-as-errors` and without coverage.
   - Leave "Require branches to be up to date before merging" off, or auto-merge waits until someone
     updates the branch.
   - If you also require pull requests, keep the required approvals at 0, or every sync waits for an
     approval (which is a way to keep a person in the loop, if you want that).
   - These checks are then required on every PR to `main`, not only sync PRs.
5. Settings > Secrets and variables > Actions > Variables: **`FORK_UPSTREAM_AUTOMERGE`** = `true` to
   turn on auto-merge. Unset (or anything else), sync PRs are opened and wait for a person.
6. Try it: Actions > Fork upstream sync > Run workflow (dry run ticked), and read the job summary.
   A dry run makes no GitHub API calls, so it does not check these settings; the first real run does.

To stop the daily sync entirely, disable the workflow (`gh workflow disable fork-upstream-sync.yml -R
apettey/wanderer`).

## Things to know

- Upstream's own workflow changes run on the sync PR before anyone reviews it (a `pull_request`
  workflow from a branch in this repository runs with this repository's secrets). Held PRs are still
  pushed; disabled upstream workflows stay disabled, but a **new** upstream workflow file is enabled by
  default. When a held PR adds one, disable it (or delete it in the PR) if the fork shouldn't run it.
- A schedule stops after 60 days without activity in the repository; GitHub then disables the
  workflow and says so. Re-enable it in the Actions tab.
- A sync PR is a normal PR: push fixes to its branch if CI fails (then it needs the review loop, and
  turn its auto-merge off until that is done). The next day's sync leaves a PR a person pushed to
  open; carry the fix over to the newer sync PR, or merge the older one first.
- Hand syncs use `sync/manual-*` branches, which the workflow never closes.
