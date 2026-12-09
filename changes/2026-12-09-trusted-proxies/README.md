# Client IP behind a reverse proxy (`WANDERER_TRUSTED_PROXIES`)

**Date:** 2026-12-09

## Description

Behind a reverse proxy Wanderer saw every client as the proxy's address, so anyone could lock the
`/admin` password fallback for everyone with 10 wrong passwords, and audit logs recorded the proxy.
With `WANDERER_TRUSTED_PROXIES` set, requests from those proxies get the client's address from
`X-Forwarded-For`.

## Settings

Turned on by `WANDERER_TRUSTED_PROXIES` (unset = upstream behaviour). Details:
[docs/fork/CONFIGURATION.md](../../docs/fork/CONFIGURATION.md#client-ip-behind-a-reverse-proxy).

## Change

- `WandererApp.Fork.TrustedProxies` parses the setting (IPs and CIDRs, IPv4/IPv6; invalid entries stop
  the app at boot) and picks the client: for a connection from a trusted proxy, the right-most
  `X-Forwarded-For` entry that is not a trusted proxy; any other connection keeps its own address.
- `WandererAppWeb.Fork.ForwardedClientIp`, the first plug in the endpoint, sets `conn.remote_ip` to it.
  So the `/admin` wrong-password limit counts per real client, and audit logs record the client's IP.
- `WandererAppWeb.Fork.AdminAccess` counts wrong passwords per IPv6 /64 instead of per IPv6 address
  (a user can usually change address inside their /64).
- **Security:**
  - upstream's per-IP request rate limits (`PhoenixDDoS`) also count per client instead of per proxy;
  - the `/admin` wrong-password limit is per client, no longer one shared limit, so many addresses
    can try many passwords: use a long random password;
  - listing a range that clients can reach Wanderer from directly, or a proxy that can be reached
    without going through Cloudflare, lets clients choose their own address; the docs say so.
- Upstream files touched: `lib/wanderer_app_web/endpoint.ex` (one line: the plug),
  `config/runtime.exs` (a 10-line block that reads and checks the setting, next to
  `WANDERER_ADMIN_CHARACTER_IDS`, and one config line), `lib/wanderer_app/env.ex` (one line: accessor).
