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
| `200 {"status":"ready"}` | Not draining, the database answers `SELECT 1` within 1 s, and (until the first success only) `WandererApp.Map.Manager` and `WandererApp.Character.TrackerManager` run. With `?scope=proxy`: not draining, and the full check, until it has passed once; after that no database query |
| `503 {"status":"not_ready","failed":[...]}` | Any check fails; `failed` names the checks (`draining`, `database`, `map_manager`, `character_tracker_manager`), never error details |

It is public and unauthenticated like any load-balancer check, sits outside the `:api` pipeline (so
`WANDERER_PUBLIC_API_DISABLED` does not affect it), sends `cache-control: no-store` and is not in the
request log. An open port is not enough: the web endpoint starts before the map and character managers.
After the first success the managers are no longer checked: `WandererApp.Map.Manager` is not restarted
if it dies, and that must not take a node that still serves pages out of the proxy.

Use the full check for the container health check (what the deploy waits on) and `?scope=proxy` for
the reverse proxy: a slow database then cannot make the proxy drop the only node and answer 503 for
everyone.

**Draining.** Creating `/tmp/wanderer.drain` in the container (`docker exec <id> touch
/tmp/wanderer.drain`) makes both scopes answer 503, so the proxy stops sending the node new requests
before it is stopped. A drain file older than the current boot is ignored, so a restarted container
serves again. No Erlang distribution is needed. (`WandererApp.Fork.Readiness.drain/0` does the same
from inside the node.)

## Rules for a zero-downtime deploy

- **Migrations must work with the release before them** (expand/contract): for a few seconds the old
  release runs against the new schema. Add columns and tables freely; to remove or rename one, first
  release code that no longer uses it, then drop it in a later release. Check this on every upstream
  sync too.
- **Run migrations once, before the new node starts** (`bin/migrate.sh`, or `entrypoint.sh db migrate`
  in the image), not on every container start.
- **Drain the old node, then stop it soon after.** A new node does no map or character work until
  traffic reaches it, but two unclustered nodes that both have users both track characters and run map
  servers. Drain, wait for the proxy to notice, stop.
