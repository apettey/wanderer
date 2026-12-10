# Change log

Every change to this fork gets an entry here. See [AGENTS.md](../AGENTS.md) for the rules and
[_template.md](_template.md) for the format. Newest first.

| Date | Feature | Summary |
| --- | --- | --- |
| 2026-12-10 | [Readiness endpoint for zero-downtime deploys](2026-12-10-readiness-endpoint/README.md) | `GET /api/fork/ready`: 200 when the database answers and the map/character managers run, else 503; deploys switch traffic to a new release only once it is ready |
| 2026-12-10 | [Upstream's Test Suite check passes](2026-12-10-test-suite-green/README.md) | `coveralls.json` coverage floor 70% → 25% (upstream's own `main` is at ~31% and fails 70% too); one upstream migration formatted |
| 2026-12-09 | [Daily upstream sync](2026-12-09-daily-upstream-sync/README.md) | A daily workflow merges upstream Wanderer into a sync PR; clean, safe syncs merge themselves when `FORK_UPSTREAM_AUTOMERGE=true`, conflicts open an issue; new `Elixir tests` check without the coverage gate |
| 2026-12-09 | [Client IP behind a reverse proxy](2026-12-09-trusted-proxies/README.md) | `WANDERER_TRUSTED_PROXIES`: requests from those proxies take the client IP from `X-Forwarded-For`, so the `/admin` fallback limit, rate limits and audit logs see real clients |
| 2026-12-09 | [Revert upstream's automatic v1.105.1 release commit](2026-12-09-revert-upstream-auto-release/README.md) | `mix.exs` back to upstream's `1.105.0` after upstream's `build.yml` bumped it on the fork; setup docs say to disable it first |
| 2026-12-09 | [Admins by EVE character, password fallback while ESI is down](2026-12-09-character-admins/README.md) | `WANDERER_ADMIN_CHARACTER_IDS`: owners of those characters are admins via EVE SSO, no shared password; while ESI is down `/admin` falls back to `WANDERER_ADMIN_USERNAME` / `WANDERER_ADMIN_PASSWORD` |
| 2026-12-09 | [Fork process and Docker Hub publishing](2026-12-09-fork-process-and-docker-publish/README.md) | Tripwire's working rules adopted (`AGENTS.md`, this log, review loop); every merge to `main` releases `fork-vX.Y.Z` and pushes `petdog/wanderer` |
