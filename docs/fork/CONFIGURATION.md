# Fork configuration

Environment variables the fork adds or changes, on top of upstream Wanderer's (see upstream's
[README.md](../../README.md) and `config/runtime.exs`). Unset means upstream behaviour.

## Admin access

| Variable | Default | Meaning |
| --- | --- | --- |
| `WANDERER_ADMIN_CHARACTER_IDS` | unset | Comma-separated EVE character IDs (e.g. `95465499,2112345678`). A user who owns one of these characters (signed in with EVE SSO) is a Wanderer admin. Spaces are ignored; anything that is not a number stops the app at boot. |
| `WANDERER_ADMINS` | unset | Upstream: comma-separated user hashes (the `CharacterOwnerHash` of the first character the user signed in with). Still works next to `WANDERER_ADMIN_CHARACTER_IDS`: a user listed in either is an admin. |
| `WANDERER_ADMIN_USERNAME` | `admin` | Upstream. Username for the `/admin` password. |
| `WANDERER_ADMIN_PASSWORD` | unset | Upstream. Password for `/admin`. With `WANDERER_ADMIN_CHARACTER_IDS` set, it is only asked for while ESI is down (see below). |

**If neither `WANDERER_ADMINS` nor `WANDERER_ADMIN_CHARACTER_IDS` is set, every signed-in user is an
admin** (upstream default for single-user installs). Set one of them on any shared install.

How `/admin` is guarded ([lib/wanderer_app_web/fork/admin_access.ex](../../lib/wanderer_app_web/fork/admin_access.ex)):

| `WANDERER_ADMIN_CHARACTER_IDS` | ESI | `/admin` |
| --- | --- | --- |
| unset | any | Upstream: the password when `WANDERER_ADMIN_PASSWORD` is set, then the user must be an admin |
| set | available | No password. Sign in with EVE SSO; the user must own a listed character |
| set | down | A user already signed in as an admin goes straight in. Anyone else gets the password prompt; the right username/password signs the browser in as the account owning the first listed character that has signed in to Wanderer before. Without `WANDERER_ADMIN_PASSWORD` there is no fallback |

**Selling or transferring a listed character:** its ID stays the same, so its new owner becomes an
admin as soon as they log in to Wanderer with it. Remove the ID first (a restart applies the change).

### When ESI counts as down

Upstream's server-status check asks ESI's `/status` every minute
([lib/wanderer_app/fork/esi_health.ex](../../lib/wanderer_app/fork/esi_health.ex) listens to it). ESI
counts as down:

- after a few minutes of failed checks (the check retries before it reports a failure), or when no
  status has arrived for 5 minutes (logged once as a warning: it can also mean the status check
  itself has stopped);
- during EVE's daily downtime, 10:58–11:02 UTC.

An EVE SSO outage while `/status` still answers is **not** detected: then nobody can sign in and the
password is not offered. Admins who were already signed in keep working.

### What the password fallback gives

The password signs the browser in as the admin character's owner, because Wanderer's admin pages need a
signed-in user, but **only for the admin pages**: opening any other page (maps, `/characters`, EVE SSO,
including the corp-wallet "Authorize" button on `/admin`) ends the session at once, and LiveView
connections to other pages are refused. Otherwise the session could link another character to the
admin account, which would then keep admin through EVE SSO.

The session holds a one-time grant that the server keeps for an hour
([lib/wanderer_app_web/fork/admin_fallback_session.ex](../../lib/wanderer_app_web/fork/admin_fallback_session.ex)).
It stops working once ESI is back, after the hour, or when Wanderer restarts, even in a saved copy of
the cookie, and even for an admin page that is still open (its next reconnect is refused).

- Every fallback sign-in is logged as a warning and a security-audit `auth_success` event, and every
  wrong password as an `auth_failure` event, with `auth_method: "admin_password_fallback"`.
- After 10 wrong passwords from one client IP (for IPv6, one /64) in 15 minutes, `/admin` answers 429 for the rest of
  that window. **Behind a reverse proxy, set `WANDERER_TRUSTED_PROXIES`** (see
  [Client IP behind a reverse proxy](#client-ip-behind-a-reverse-proxy)): without it Wanderer sees the
  proxy's address, all clients share one counter, and anyone can lock the fallback for everyone for
  15 minutes by sending 10 wrong passwords. An admin who was already signed in before ESI went down
  is not affected either way.
- The fallback window is predictable (daily downtime), so use a long random password.
- Grants and the wrong-password counter are kept in each node's memory. Run one node (as we do) or
  use sticky sessions: on another node a fallback session simply ends, and with N nodes the
  wrong-password limit is 10 per node.

Finding a character ID: it is the number in the character's zKillboard or EVE Who URL, e.g.
`https://zkillboard.com/character/95465499/`.

## Client IP behind a reverse proxy

| Variable | Default | Meaning |
| --- | --- | --- |
| `WANDERER_TRUSTED_PROXIES` | unset | Comma-separated IP addresses and CIDR ranges, IPv4 or IPv6, of the reverse proxies in front of Wanderer (e.g. `172.20.0.5`, the proxy container's fixed address). Anything that is not an address or range stops the app at boot. |

Unset (upstream behaviour), Wanderer takes the client's IP from the connection, which behind a proxy is
the proxy's. Set, and only for connections **from** a listed proxy, the client is the right-most
`X-Forwarded-For` entry that is not a listed proxy
([lib/wanderer_app/fork/trusted_proxies.ex](../../lib/wanderer_app/fork/trusted_proxies.ex)). Requests
from anywhere else keep their own address, whatever they send in `X-Forwarded-For`.

That address is used everywhere Wanderer uses the client IP: the `/admin` wrong-password limit, audit
and security logs, and upstream's per-IP request rate limits (`PhoenixDDoS`), which behind a proxy
otherwise count all clients together.

- **List only the proxies.** Any address in the setting can send Wanderer any `X-Forwarded-For` and
  so pick its own client IP: a fresh wrong-password counter and rate limit on every request, and any
  address it likes in the audit logs. Prefer the proxy's fixed address (or a network that only the
  proxy and Wanderer are on) over a broad range like `172.16.0.0/12`, which covers every Docker
  network and other containers on the host. If Wanderer's port is published on the host, connections
  to it can arrive from the Docker network's gateway (`x.x.x.1`): don't trust a range that includes it.
- The proxy next to Wanderer must append the address it received the request from to
  `X-Forwarded-For`, or set the header to the client's address (nginx with
  `$proxy_add_x_forwarded_for`, Traefik, and Caddy do: Caddy replaces the header with its peer's
  address unless that peer is in Caddy's own `trusted_proxies`).
- Behind Cloudflare, either have that proxy set `X-Forwarded-For` from `CF-Connecting-IP` (as ours
  does), or set Caddy's `trusted_proxies` to Cloudflare's ranges **and** list them here as well. With
  only one of the two, the client is Cloudflare's edge address and clients share counters again.
  Either way the proxy must accept connections **only from Cloudflare** (firewall to Cloudflare's
  ranges, Authenticated Origin Pulls, or a tunnel): otherwise anyone who finds the origin can connect
  to it directly with a made-up `CF-Connecting-IP` and pick their own client IP.
- With the setting on, each client has its own wrong-password limit, so the `/admin` password is no
  longer protected by one shared limit for everyone: many addresses (a botnet) can try many
  passwords. Use a long random password.
