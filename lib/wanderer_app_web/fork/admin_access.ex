defmodule WandererAppWeb.Fork.AdminAccess do
  @moduledoc """
  Guards `/admin`, in place of upstream's `admin_basic_auth`.

  * `WANDERER_ADMIN_CHARACTER_IDS` not set: upstream behaviour (basic auth
    when `WANDERER_ADMIN_PASSWORD` is set).
  * Set, and ESI is available: no password. The user signs in with EVE SSO
    and is an admin when they own a listed character (checked by
    `WandererAppWeb.UserAuth.on_mount(:ensure_admin, ...)`).
  * Set, and ESI is down: a user already signed in as an admin goes through.
    Anyone else is asked for `WANDERER_ADMIN_USERNAME` /
    `WANDERER_ADMIN_PASSWORD`; when those match, the session is signed in as
    the account owning the first listed admin character that has logged in
    before (a database lookup, no ESI needed), because the admin pages need
    a signed-in user. `WandererAppWeb.Fork.AdminFallbackSession` keeps that
    session to the admin pages, for an hour, while ESI is down. Without `WANDERER_ADMIN_PASSWORD` there is no
    fallback.

  Wrong passwords are audited and limited to 10 per client IP (IPv6: per /64)
  per 15 minutes. Behind a reverse proxy, set `WANDERER_TRUSTED_PROXIES`
  (`WandererAppWeb.Fork.ForwardedClientIp`), or all clients share one counter.
  """

  @behaviour Plug

  import Plug.Conn

  require Logger

  alias WandererApp.Audit.RequestContext
  alias WandererApp.Env
  alias WandererApp.Fork.{Admins, EsiHealth}

  @max_failures 10
  @failure_window_ms :timer.minutes(15)

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    cond do
      not Admins.character_admins_enabled?() ->
        WandererAppWeb.BasicAuth.admin_basic_auth(conn, [])

      EsiHealth.available?() ->
        conn

      session_user_is_admin?(conn) ->
        conn

      is_nil(Env.admin_password()) ->
        conn

      true ->
        password_fallback(conn)
    end
  end

  defp session_user_is_admin?(conn) do
    case get_session(conn, :user_id) do
      nil ->
        false

      user_id ->
        case WandererApp.Api.User.by_id(user_id, load: :characters) do
          {:ok, user} -> Admins.admin?(user)
          _ -> false
        end
    end
  end

  defp password_fallback(conn) do
    ip = RequestContext.get_ip_address(conn)
    bucket = throttle_bucket(conn.remote_ip, ip)

    if failures(bucket) >= @max_failures do
      conn
      |> put_resp_content_type("text/plain")
      |> send_resp(429, "Too many wrong admin passwords. Try again in 15 minutes.")
      |> halt()
    else
      checked =
        Plug.BasicAuth.basic_auth(conn,
          username: Env.admin_username(),
          password: Env.admin_password(),
          realm: "Wanderer admin (ESI unavailable)"
        )

      cond do
        not checked.halted ->
          sign_in_fallback_admin(checked, ip)

        get_req_header(conn, "authorization") != [] ->
          # Credentials were sent and were wrong (no header = the first prompt)
          record_failure(bucket)

          WandererApp.SecurityAudit.log_auth_event(:auth_failure, nil, %{
            auth_method: "admin_password_fallback",
            ip_address: ip,
            user_agent: RequestContext.get_user_agent(conn)
          })

          checked

        true ->
          checked
      end
    end
  end

  defp sign_in_fallback_admin(conn, ip) do
    case Admins.fallback_admin_user() do
      {:ok, user} ->
        Logger.warning(
          "Admin password fallback used while ESI is unavailable; signed in as user #{user.id} from #{ip}"
        )

        WandererApp.SecurityAudit.log_auth_event(:auth_success, user.id, %{
          auth_method: "admin_password_fallback",
          ip_address: ip,
          user_agent: RequestContext.get_user_agent(conn)
        })

        WandererAppWeb.Fork.AdminFallbackSession.grant(conn, user.id)

      {:error, :no_admin_character} ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(
          503,
          "ESI is unavailable and none of the characters in WANDERER_ADMIN_CHARACTER_IDS " <>
            "has logged in to Wanderer yet, so there is no admin account to sign in to."
        )
        |> halt()
    end
  end

  @doc """
  What wrong passwords are counted by: the client's IP address, or for IPv6 its
  /64 (one user or site usually has a whole /64 and could change addresses
  inside it at will).
  """
  def throttle_bucket({0, 0, 0, 0, 0, 0xFFFF, _, _}, ip), do: ip

  def throttle_bucket({a, b, c, d, _, _, _, _}, _ip),
    do: :inet.ntoa({a, b, c, d, 0, 0, 0, 0}) |> to_string() |> Kernel.<>("/64")

  def throttle_bucket(_remote_ip, ip), do: ip

  defp failure_key(bucket), do: "fork_admin_fallback_failures:#{bucket}"

  defp failures(bucket) do
    case WandererApp.Cache.lookup(failure_key(bucket), 0) do
      {:ok, count} when is_integer(count) -> count
      _ -> 0
    end
  end

  # Nebulex sets the TTL only when incr creates the key, so the window starts at
  # the first failure and later failures don't extend it.
  defp record_failure(bucket),
    do: WandererApp.Cache.incr(failure_key(bucket), 1, ttl: @failure_window_ms)
end
