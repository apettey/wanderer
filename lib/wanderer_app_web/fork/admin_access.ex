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
    a signed-in user. Without `WANDERER_ADMIN_PASSWORD` there is no fallback.
  """

  @behaviour Plug

  import Plug.Conn

  require Logger

  alias WandererApp.Env
  alias WandererApp.Fork.{Admins, EsiHealth}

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
    conn =
      Plug.BasicAuth.basic_auth(conn,
        username: Env.admin_username(),
        password: Env.admin_password(),
        realm: "Wanderer admin (ESI unavailable)"
      )

    if conn.halted do
      conn
    else
      sign_in_fallback_admin(conn)
    end
  end

  defp sign_in_fallback_admin(conn) do
    case Admins.fallback_admin_user() do
      {:ok, user} ->
        Logger.warning(
          "Admin password fallback used while ESI is unavailable; signed in as user #{user.id}"
        )

        WandererApp.SecurityAudit.log_auth_event(:auth_success, user.id, %{
          auth_method: "admin_password_fallback",
          ip_address: conn.remote_ip |> :inet.ntoa() |> to_string(),
          user_agent: conn |> get_req_header("user-agent") |> List.first()
        })

        conn
        |> configure_session(renew: true)
        |> put_session(:user_id, user.id)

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
end
