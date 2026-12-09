# Fork configuration

Environment variables the fork adds or changes, on top of upstream Wanderer's (see upstream's
[README.md](../../README.md) and `config/runtime.exs`). Unset means upstream behaviour.

## Admin access

| Variable | Default | Meaning |
| --- | --- | --- |
| `WANDERER_ADMIN_CHARACTER_IDS` | unset | Comma-separated EVE character IDs (e.g. `95465499,2112345678`). A user who owns one of these characters (signed in with EVE SSO) is a Wanderer admin. Spaces are ignored. |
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

ESI counts as down when upstream's server-status check (`/status`, every minute) fails, during EVE's
daily downtime (10:58–11:02 UTC), or when no status has arrived for 5 minutes
([lib/wanderer_app/fork/esi_health.ex](../../lib/wanderer_app/fork/esi_health.ex)). Every fallback
sign-in is logged as a warning and a security-audit `auth_success` event with
`auth_method: "admin_password_fallback"`.

Finding a character ID: it is the number in the character's zKillboard or EVE Who URL, e.g.
`https://zkillboard.com/character/95465499/`.
