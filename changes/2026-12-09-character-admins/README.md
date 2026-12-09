# Admins by EVE character, password fallback while ESI is down

**Date:** 2026-12-09

## Description

`/admin` no longer needs a shared username and password: owners of the EVE characters listed in
`WANDERER_ADMIN_CHARACTER_IDS` are admins after signing in with EVE SSO. While ESI is down (so nobody
can sign in), `/admin` falls back to `WANDERER_ADMIN_USERNAME` / `WANDERER_ADMIN_PASSWORD`.

## Settings

Turned on by `WANDERER_ADMIN_CHARACTER_IDS` (unset = upstream behaviour). Details:
[docs/fork/CONFIGURATION.md](../../docs/fork/CONFIGURATION.md#admin-access).

## Change

- `WandererApp.Fork.Admins` decides admin: user hash in `WANDERER_ADMINS` (upstream) or a linked,
  non-deleted character in `WANDERER_ADMIN_CHARACTER_IDS`; neither set = everyone (upstream default).
- `WandererApp.Fork.EsiHealth` follows upstream's server-status broadcasts: ESI is down on the
  offline placeholder, daily downtime, or no status for 5 minutes.
- `WandererAppWeb.Fork.AdminAccess` replaces `admin_basic_auth` on `/admin`: no password while ESI is
  up; while it is down, signed-in admins pass and anyone else needs the password, which signs the
  browser in as the account of the first listed character known to Wanderer (logged and audited;
  wrong passwords audited and limited to 10 per IP per 15 minutes).
- `WandererAppWeb.Fork.AdminFallbackSession` keeps those sessions to the admin pages: the cookie holds
  a grant the server keeps for an hour (expired, revoked on restart, or once ESI is back); as a plug
  in the `:browser` pipeline it ends the session outside `/admin`, and as the first `on_mount` hook of
  the authenticated live sessions it refuses LiveView mounts of other views.
- **Security:**
  - with the variable set and ESI up, `/admin` no longer asks for the password on top of the admin
    check; only owners of the listed characters get in;
  - while ESI is down, the password signs in as the admin character's owner, limited to `/admin`
    (any other page ends the session, so no character can be linked to that account) and to an hour;
  - a listed character that is sold or transferred makes its new owner an admin: remove the ID first.
- Upstream files touched (one-line calls into the fork modules): `config/runtime.exs`,
  `lib/wanderer_app/env.ex`, `lib/wanderer_app/application.ex` (starts `EsiHealth`),
  `lib/wanderer_app_web/router.ex` (`:admin_bauth` and `:browser` pipelines, one `on_mount` line in the
  `:admin`, `:authenticated` and admin error-tracker live sessions), `controllers/plugs/set_user.ex`,
  `controllers/user_auth.ex`, `controllers/plugs/check_json_api_auth.ex` (role check).
