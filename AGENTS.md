# Working rules for this repository

These rules apply to everyone changing this repo: people and AI agents alike.

This is a fork of [Wanderer](https://github.com/wanderer-industries/wanderer) (upstream, `main` branch),
kept at [apettey/wanderer](https://github.com/apettey/wanderer). We build features on it here, and we must
keep being able to pull in upstream's changes. The rules follow the ones in
[apettey/tripwire](https://github.com/apettey/tripwire/blob/main/AGENTS.md), adapted to Elixir/Phoenix.

## 0. Context

- Wanderer is an EVE Online wormhole mapper: Elixir, Phoenix LiveView, Ash, PostgreSQL, a React map in
  `assets/`. Users sign in with EVE SSO; each user owns one or more EVE characters.
- Upstream's own docs: [README.md](README.md), [test/README.md](test/README.md),
  [test/STANDARDS.md](test/STANDARDS.md).
- Fork docs live in [docs/fork/](docs/fork/): releasing ([RELEASING.md](docs/fork/RELEASING.md)) and
  configuration we added ([CONFIGURATION.md](docs/fork/CONFIGURATION.md)).

## 1. Log every change in `changes/` (required)

Every change you make — a feature, fix, config or infrastructure change — gets a change-log entry in the
same commit or PR. No entry, no merge.

- Create a folder `changes/YYYY-MM-DD-<feature-name>/` (lower-case, hyphenated feature name).
- Inside it, write `README.md` from [changes/_template.md](changes/_template.md):
  - **Feature**: the feature name
  - **Description**: one to three sentences on what changed and why
  - **Before / After**: screenshots, if the change is visible in the UI
  - **Change**: if there's nothing visual, a short description of what is different instead
- Screenshots go next to the README as `before.png` and `after.png` (`.jpg` is fine). Take "before"
  from the dev stack *before* you start editing, and "after" once the change works.
- Add a row to the table in [changes/README.md](changes/README.md), newest first.
- Updating an existing feature? Add a new entry; don't rewrite old ones.

Keep entries short. They are a log, not documentation. (Upstream's `CHANGELOG.md` is theirs, generated
by their release tooling: don't edit it.)

## 2. New behaviour is opt-in

Wanderer is configured with environment variables (`config/runtime.exs`). Every fork feature that
changes how the app behaves must answer **"how is it turned on or off?"** before it is built, and the
answer goes in the PR and the change-log entry.

- **Default: behind a setting.** A fork feature that changes upstream behaviour (auth, permissions,
  tracking, anything an operator would notice) is controlled by a `WANDERER_*` environment variable.
  When it is unset, the app behaves exactly like upstream.
- User-facing UI additions where a user could reasonably prefer to work without them get a per-user
  toggle, on by default, like upstream's own user settings.
- Bug fixes and pure improvements usually need neither; say why in the PR.
- Document every new variable in [docs/fork/CONFIGURATION.md](docs/fork/CONFIGURATION.md).

## 3. Stay easy to sync with upstream

Upstream changes are merged in from `wanderer-industries/wanderer`. Every line we change in an upstream
file is a line that can conflict later.

- **Prefer new files over editing upstream files.** Put fork code in fork-owned places:
  - Elixir: `lib/wanderer_app/fork/`, `lib/wanderer_app_web/fork/` (modules `WandererApp.Fork.*`,
    `WandererAppWeb.Fork.*`)
  - tests: `test/unit/fork/` (and `test/integration/fork/` if needed)
  - CI and scripts: `.github/workflows/fork-*.yml`, `.github/scripts/`
  - docs and log: `docs/fork/`, `changes/`, `AGENTS.md`
- When you must edit an upstream file, keep the edit **small and local**: call into a fork module
  instead of writing the logic inline; don't reformat, re-indent, reorder, rename, or "tidy" surrounding
  code, don't run `mix format` over whole upstream files, and don't change line endings.
  Mention the touched upstream files in the change-log entry.
- Don't edit upstream's workflows (`build.yml`, `test.yml`, ...); add `fork-*.yml` ones instead.
- Upstream syncs are their own PRs ("Sync upstream Wanderer ..."): `git fetch upstream` and merge
  `upstream/main` into a branch from `main`. Don't mix them with feature work. Don't push upstream's
  `vX.Y.Z` tags here (ours are `fork-vX.Y.Z`). A daily workflow opens them, and merges the clean ones
  when that is turned on; it opens an issue when a sync needs doing by hand. See
  [docs/fork/UPSTREAM-SYNC.md](docs/fork/UPSTREAM-SYNC.md).
- New settings are read in `config/runtime.exs` with a `WandererApp.Env` accessor, next to the
  upstream ones they relate to.

## 4. Develop and test

- Dev environment: upstream's devcontainer ([.devcontainer/](.devcontainer/)), or Elixir 1.17 /
  OTP 26 (see `.tool-versions`) with PostgreSQL.
- Tests: `mix test` (needs PostgreSQL, see `config/test.exs`). Fork logic goes in pure functions that
  `test/unit/fork/` can test without the database where possible.
- `MIX_ENV=test mix compile --warnings-as-errors` must pass.
- Never commit `.env`, secrets, EVE SSO client secrets, or Docker Hub credentials.
- Before opening a PR that touches the app or the `Dockerfile`, make sure the image still builds:
  `docker build -t wanderer:local .`

## 5. Commits and PRs

- One feature per PR, branched from `main`. Describe what changed and link the change-log entry.
- Every feature goes through a **review loop before its PR**: a fresh reviewer (a new agent or person
  that didn't write the code) checks `git diff origin/main...HEAD` against the spec and these rules —
  correctness and edge cases, the rules above (change log, opt-in setting, fork-owned files, small
  upstream edits listed), security, tests — and reports each finding with file:line. The author fixes
  every finding (or answers why it isn't one), and the reviewer reviews the new diff again. Repeat until
  a round has **no findings**, and note the number of rounds in the PR body.
  Exception: an automated upstream sync PR that merged cleanly, isn't held for review
  (`sync:needs-review`) and passes the required checks needs no review loop. Held syncs, hand syncs
  and sync PRs someone changed do ([docs/fork/UPSTREAM-SYNC.md](docs/fork/UPSTREAM-SYNC.md)).
- Merge with a **merge commit** (not squash/rebase).
- Every merge to `main` is released automatically: it gets a `fork-vX.Y.Z` tag, a GitHub Release and the
  `petdog/wanderer:latest` image, so `main` must always build and run.
- The version bump follows the PR: docs-only is no release, anything else is patch. Label new features
  `semver:minor`; override with `semver:major` / `semver:minor` / `semver:patch` / `semver:skip`
  (breaking changes need `semver:major`). Rules: [docs/fork/RELEASING.md](docs/fork/RELEASING.md).
- Releases are deployed from `apettey/eve-infrastructure`. If your change needs new env vars, secrets
  or schema changes there, say so in the PR and update eve-infrastructure in a matching PR.

## 6. Security

Admin access, ACLs and map permissions guard other people's data. Don't widen who can see or change
something without saying so in the change-log entry, and log fixes like any other change. Don't add
analytics, tracking, or calls to new third-party hosts without saying so in the change-log entry.
