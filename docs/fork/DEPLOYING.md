# Deploying without downtime

Wanderer keeps maps and character tracking in memory on one node and has no clustering, so a deploy
can't hand state from the old node to the new one. What it can do is avoid serving errors: start the
new release next to the old one, send traffic to it once it is ready, then stop the old one. Browsers
see LiveView's brief "reconnecting", not an error page.

Our production setup (blue/green slots behind Caddy) lives in
[apettey/eve-infrastructure](https://github.com/apettey/eve-infrastructure), `stacks/wanderer/` and
`docs/apps/wanderer.md`.

## Readiness check

`GET /api/fork/ready` ([readiness.ex](../../lib/wanderer_app/fork/readiness.ex)):

| Answer | When |
| --- | --- |
| `200 {"status":"ready"}` | The database answers `SELECT 1` within 2 s and `WandererApp.Map.Manager` and `WandererApp.Character.TrackerManager` run |
| `503 {"status":"not_ready","failed":[...]}` | Any check fails; `failed` names the checks (`database`, `map_manager`, `character_tracker_manager`), never error details |

It is public and unauthenticated like any load-balancer check, sits outside the `:api` pipeline (so
`WANDERER_PUBLIC_API_DISABLED` does not affect it), and sends `cache-control: no-store`. An open port
is not enough: the web endpoint starts before the map and character managers.

## Rules for a zero-downtime deploy

- **Migrations must work with the release before them** (expand/contract): for a few seconds the old
  release runs against the new schema. Add columns and tables freely; to remove or rename one, first
  release code that no longer uses it, then drop it in a later release. Check this on every upstream
  sync too.
- **Run migrations once, before the new node starts** (`bin/migrate.sh`, or `entrypoint.sh db migrate`
  in the image), not on every container start.
- **Keep both nodes up for as little time as possible.** Two unclustered nodes both track characters
  and run map servers; stop the old one as soon as traffic has moved.
