defmodule WandererAppWeb.Fork.AdminFallbackSession do
  @moduledoc """
  Ends sessions opened by the admin password fallback
  (`WandererAppWeb.Fork.AdminAccess`) on any page outside `/admin`, once ESI
  is available again, or an hour after the sign-in, whichever comes first.
  Runs in the `:browser` pipeline, before the user is loaded.

  Keeping the session to `/admin` matters: elsewhere (`/characters`, the SSO
  callback) it could link a new character to the admin account, which would
  then keep admin through EVE SSO after the session ends. The admin
  LiveViews connect over `/live`, which is not in the `:browser` pipeline.

  A LiveView page that is already open keeps its connection until it
  reconnects or the page is reloaded.
  """

  @behaviour Plug

  import Plug.Conn

  require Logger

  alias WandererApp.Fork.EsiHealth
  alias WandererAppWeb.Fork.AdminAccess

  @max_age_seconds 3600

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    case get_session(conn, AdminAccess.session_key()) do
      nil ->
        conn

      signed_in_at ->
        if not admin_path?(conn.request_path) or
             expired?(signed_in_at, System.system_time(:second), EsiHealth.available?()) do
          Logger.info("Ending admin password-fallback session (#{conn.request_path})")

          # A fresh, empty session (not :drop, so later writes in this request
          # such as the CSRF token are still stored)
          conn
          |> clear_session()
          |> configure_session(renew: true)
        else
          conn
        end
    end
  end

  @doc false
  def admin_path?("/admin"), do: true
  def admin_path?("/admin/" <> _), do: true
  def admin_path?(_path), do: false

  @doc false
  def expired?(signed_in_at, now, esi_available?)
  def expired?(_signed_in_at, _now, true), do: true

  def expired?(signed_in_at, now, false) when is_integer(signed_in_at),
    do: now - signed_in_at >= @max_age_seconds

  def expired?(_signed_in_at, _now, _esi_available?), do: true
end
