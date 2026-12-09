defmodule WandererAppWeb.Fork.AdminFallbackSession do
  @moduledoc """
  Ends sessions opened by the admin password fallback
  (`WandererAppWeb.Fork.AdminAccess`) once ESI is available again, or an hour
  after the sign-in, whichever comes first. Runs in the `:browser` pipeline,
  before the user is loaded, so every page (not only `/admin`) checks it.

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
        if expired?(signed_in_at, System.system_time(:second), EsiHealth.available?()) do
          Logger.info("Ending admin password-fallback session")

          conn
          |> clear_session()
          |> configure_session(drop: true)
        else
          conn
        end
    end
  end

  @doc false
  def expired?(signed_in_at, now, esi_available?)
  def expired?(_signed_in_at, _now, true), do: true

  def expired?(signed_in_at, now, false) when is_integer(signed_in_at),
    do: now - signed_in_at >= @max_age_seconds

  def expired?(_signed_in_at, _now, _esi_available?), do: true
end
