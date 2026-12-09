defmodule WandererAppWeb.Fork.AdminFallbackSession do
  @moduledoc """
  The session opened by the admin password fallback
  (`WandererAppWeb.Fork.AdminAccess`) while ESI is down.

  It is only good for the admin pages, for at most an hour, and only while ESI
  is still down:

    * The session cookie holds a random grant token, not a timestamp. The
      grant lives in `WandererApp.Cache` for an hour, so it expires (and a
      restart revokes it) whatever the cookie says. Wanderer's sessions are
      cookies the server can't otherwise revoke.
    * As a plug in the `:browser` pipeline, it ends the session on any page
      outside `/admin`. Elsewhere (`/characters`, the SSO callback) the session
      could link a new character to the admin account, which would then keep
      admin through EVE SSO.
    * As an `on_mount` hook (first in the router's authenticated
      `live_session`s), it applies the same rules to LiveView websocket
      mounts, which don't go through the `:browser` pipeline: only the admin
      views mount, and only with a valid grant while ESI is down.
  """

  @behaviour Plug

  import Plug.Conn

  require Logger

  alias WandererApp.Fork.EsiHealth

  @session_key "fork_admin_fallback"
  @max_age_ms :timer.hours(1)

  @admin_views [
    WandererAppWeb.AdminLive,
    WandererAppWeb.AdminMapsLive,
    WandererAppWeb.AdminCharactersLive
  ]

  @doc "Signs `conn` in as `user_id` through the fallback (session renewed)."
  def grant(conn, user_id) do
    # A new password entry replaces this browser's previous grant
    revoke(get_session(conn, @session_key))
    token = 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    :ok = WandererApp.Cache.insert(cache_key(token), user_id, ttl: @max_age_ms)

    conn
    |> configure_session(renew: true)
    |> put_session(:user_id, user_id)
    |> put_session(@session_key, token)
  end

  @doc false
  def session_key, do: @session_key

  # Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    case get_session(conn, @session_key) do
      nil ->
        conn

      token ->
        if admin_path?(conn.request_path) and
             allowed?(token, get_session(conn, :user_id), EsiHealth.available?()) do
          conn
        else
          Logger.info("Ending admin password-fallback session (#{conn.request_path})")
          revoke(token)

          # A fresh, empty session (not :drop, so later writes in this request
          # such as the CSRF token are still stored)
          conn
          |> clear_session()
          |> configure_session(renew: true)
        end
    end
  end

  # LiveView

  def on_mount(:check, _params, session, socket) do
    case session[@session_key] do
      nil ->
        {:cont, socket}

      token ->
        if admin_view?(socket.view) and
             allowed?(token, session["user_id"], EsiHealth.available?()) do
          {:cont, socket}
        else
          {:halt, Phoenix.LiveView.redirect(socket, to: "/welcome")}
        end
    end
  end

  # Rules

  @doc false
  def admin_path?("/admin"), do: true
  def admin_path?("/admin/" <> _), do: true
  def admin_path?(_path), do: false

  @doc false
  def admin_view?(view) when view in @admin_views, do: true

  def admin_view?(view) when is_atom(view),
    do: String.starts_with?(Atom.to_string(view), "Elixir.ErrorTracker.Web.")

  def admin_view?(_view), do: false

  @doc false
  # Valid while ESI is down and the grant for this user still exists
  def allowed?(_token, _user_id, true = _esi_available?), do: false

  def allowed?(token, user_id, false) when is_binary(token) and not is_nil(user_id) do
    case WandererApp.Cache.lookup(cache_key(token)) do
      {:ok, ^user_id} -> true
      _ -> false
    end
  end

  def allowed?(_token, _user_id, _esi_available?), do: false

  defp revoke(token) when is_binary(token), do: WandererApp.Cache.delete(cache_key(token))
  defp revoke(_token), do: :ok

  defp cache_key(token), do: "fork_admin_fallback:#{token}"
end
