defmodule WandererApp.Fork.EsiHealth do
  @moduledoc """
  Remembers whether EVE's ESI is reachable, for the admin login fallback
  (see `WandererAppWeb.Fork.AdminAccess`).

  It does not call ESI itself: it listens to the `"server_status"` broadcasts
  that `WandererApp.Server.ServerStatusTracker` already sends about once a
  minute. ESI counts as available when the latest status is a real one
  (not the tracker's offline placeholder or daily downtime) and is recent.
  """

  use GenServer

  require Logger

  # The tracker refreshes every minute and only reports a failure after a few
  # retries, so a status older than this means ESI has stopped answering.
  @stale_after_ms :timer.minutes(5)

  # Statuses the tracker sends when ESI did not answer or during daily downtime.
  @offline_versions ["0", "downtime"]

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  True when ESI is reachable. If the process is not running (for example in
  tests), ESI is treated as available so the normal EVE SSO path is used.
  Tests can force the answer with
  `Application.put_env(:wanderer_app, :fork_esi_available, true | false)`.
  """
  @spec available?() :: boolean()
  def available? do
    case Application.get_env(:wanderer_app, :fork_esi_available) do
      forced when is_boolean(forced) ->
        forced

      _ ->
        case Process.whereis(__MODULE__) do
          nil -> true
          pid -> GenServer.call(pid, :available?)
        end
    end
  catch
    :exit, _ -> false
  end

  @impl true
  def init(_opts) do
    Phoenix.PubSub.subscribe(WandererApp.PubSub, "server_status")
    {:ok, %{status: :unknown, updated_at: now(), started_at: now(), warned_stale: false}}
  end

  @impl true
  def handle_call(:available?, _from, state) do
    now = now()
    available = available?(state, now)
    {:reply, available, maybe_warn_stale(state, available, now)}
  end

  @impl true
  def handle_info({:server_status, status}, state),
    do: {:noreply, %{state | status: classify(status), updated_at: now(), warned_stale: false}}

  def handle_info(_message, state), do: {:noreply, state}

  @doc false
  # :unknown is the state before the first status arrives: allow logins while
  # the tracker starts up, but not forever.
  def available?(%{status: :up, updated_at: updated_at}, now),
    do: now - updated_at <= @stale_after_ms

  def available?(%{status: :unknown, started_at: started_at}, now),
    do: now - started_at <= @stale_after_ms

  def available?(_state, _now), do: false

  @doc false
  def classify(%{server_version: version}) when version in @offline_versions, do: :down
  def classify(%{server_version: version}) when is_binary(version), do: :up
  def classify(_status), do: :down

  # "No status for 5 minutes" can also mean upstream's ServerStatusTracker has
  # stopped (it is not restarted), which would leave the password fallback on:
  # say so once, so an operator can tell it from a real ESI outage.
  defp maybe_warn_stale(%{status: status, warned_stale: false} = state, false, _now)
       when status in [:up, :unknown] do
    Logger.warning(
      "#{inspect(__MODULE__)}: no ESI server status for over 5 minutes; treating ESI as down " <>
        "(admin password fallback is on). If ESI is up, check WandererApp.Server.ServerStatusTracker."
    )

    %{state | warned_stale: true}
  end

  defp maybe_warn_stale(state, _available, _now), do: state

  defp now, do: System.monotonic_time(:millisecond)
end
