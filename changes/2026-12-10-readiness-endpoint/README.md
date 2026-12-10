# Readiness endpoint for zero-downtime deploys

**Date:** 2026-12-10

## Description

`GET /api/fork/ready` answers 200 when the node can take traffic (database answers, map and character
managers started) and 503 otherwise, or once the deploy has drained the node. Deploys use it to start a new release next to the old one and
switch traffic only once it is ready (blue/green in eve-infrastructure), instead of stopping Wanderer
first. How it fits together: [docs/fork/DEPLOYING.md](../../docs/fork/DEPLOYING.md).

## Settings

None, because it only adds a read-only route; nothing upstream behaves differently. The route is public
and unauthenticated (like any load-balancer check); its body names failed checks only, never error
details, so it reveals no more than whether the site is up.

## Change

- New: `lib/wanderer_app/fork/readiness.ex`, `lib/wanderer_app_web/fork/readiness_controller.ex`,
  `lib/wanderer_app_web/fork/request_log.ex`, `test/unit/fork/readiness_test.exs`, `docs/fork/DEPLOYING.md`.
- Upstream files touched: `lib/wanderer_app_web/router.ex` (one route, outside the `:api` pipeline so
  `WANDERER_PUBLIC_API_DISABLED` cannot turn it off) and `lib/wanderer_app_web/endpoint.ex` (`Plug.Telemetry`
  gets a `log:` function that skips the probe and keeps every other request at upstream's `:info`).
