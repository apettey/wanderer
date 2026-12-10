defmodule WandererApp.Fork.Readiness do
  @moduledoc """
  Says whether this node is ready to take traffic, for zero-downtime (blue/green)
  deploys: the deploy waits for it before switching traffic over, and the reverse
  proxy health-checks it (see `docs/fork/DEPLOYING.md`).

  Two scopes:

  - `:full` (the container health check the deploy waits on): not draining, the
    database answers, and, until the first success, the map and character
    managers run. The web endpoint starts before them, so a listening port alone
    is not enough. After that first success the managers are no longer checked:
    `WandererApp.Map.Manager` is not restarted if it dies, and a node that still
    serves pages must not drop out of the proxy for it.
  - `:proxy` (the reverse proxy's probe): not draining; until `:full` has passed
    once, it runs `:full` itself (so it works without a container health check
    that calls `:full`), and after that it queries nothing, so a slow database
    cannot make the proxy drop the only node and answer 503 for everyone.

  Draining: the deploy creates the drain file in the old container
  (`docker exec <id> touch /tmp/wanderer.drain`), or calls `drain/0`; from then
  on both scopes fail, so the proxy moves traffic away before the node is
  stopped. A drain file older than this boot is ignored, so a restarted
  container serves again.
  """

  @db_timeout_ms 1_000
  @started_key {__MODULE__, :started}
  @draining_key {__MODULE__, :draining}
  @default_drain_file "/tmp/wanderer.drain"

  @default_processes [WandererApp.Map.Manager, WandererApp.Character.TrackerManager]

  @type result :: :ok | {:error, term()}

  @doc """
  Runs every check. Returns `{:ok, checks}` when all pass, else `{:error, checks}`,
  where `checks` is a keyword list of `name => :ok | {:error, reason}`.
  """
  @spec check(:full | :proxy) :: {:ok | :error, keyword(result())}
  def check(scope \\ :full)

  def check(:full) do
    result = evaluate(draining_check() ++ [{:database, database()}] ++ startup_checks())

    with {:ok, _} <- result, do: :persistent_term.put(@started_key, true)

    result
  end

  def check(:proxy) do
    if :persistent_term.get(@started_key, false),
      do: evaluate(draining_check()),
      else: check(:full)
  end

  @doc """
  Marks this node as draining: from now on `check/0` fails, so the proxy stops
  sending it new requests. Same effect as creating the drain file. Only a restart
  undoes it.
  """
  @spec drain() :: :ok
  def drain, do: :persistent_term.put(@draining_key, true)

  @doc false
  # For tests: forget the first success and any drain.
  def reset do
    :persistent_term.erase(@started_key)
    :persistent_term.erase(@draining_key)
    :ok
  end

  defp draining_check do
    if :persistent_term.get(@draining_key, false) or drain_file?(),
      do: [draining: {:error, :draining}],
      else: []
  end

  @doc "True when the drain file exists and was created during this boot."
  @spec drain_file?(String.t()) :: boolean()
  def drain_file?(path \\ drain_file()) do
    case File.stat(path, time: :posix) do
      {:ok, %{mtime: mtime}} -> mtime >= boot_time_s()
      {:error, _} -> false
    end
  end

  defp drain_file,
    do: Application.get_env(:wanderer_app, :fork_drain_file, @default_drain_file)

  # Wall-clock time this VM started, in seconds (minus 1 s for rounding).
  defp boot_time_s do
    {uptime_ms, _} = :erlang.statistics(:wall_clock)
    System.os_time(:second) - div(uptime_ms, 1000) - 1
  end

  defp startup_checks do
    if :persistent_term.get(@started_key, false),
      do: [],
      else: Enum.map(processes(), &{process_key(&1), process(&1)})
  end

  @doc "Turns individual check results into the overall answer."
  @spec evaluate(keyword(result())) :: {:ok | :error, keyword(result())}
  def evaluate(checks) do
    if Enum.all?(checks, fn {_name, result} -> result == :ok end),
      do: {:ok, checks},
      else: {:error, checks}
  end

  @doc "Names of the checks that failed, safe to show publicly (no reasons)."
  @spec failed(keyword(result())) :: [String.t()]
  def failed(checks) do
    for {name, result} <- checks, result != :ok, do: to_string(name)
  end

  @doc "`:ok` when a process is registered under `name` and alive."
  @spec process(atom()) :: result()
  def process(name) do
    case Process.whereis(name) do
      pid when is_pid(pid) -> if Process.alive?(pid), do: :ok, else: {:error, :not_alive}
      nil -> {:error, :not_running}
    end
  end

  defp database do
    case Ecto.Adapters.SQL.query(WandererApp.Repo, "SELECT 1", [], timeout: @db_timeout_ms) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  rescue
    e -> {:error, e}
  catch
    :exit, reason -> {:error, reason}
  end

  # Tests (where the managers do not run) override the list.
  defp processes,
    do: Application.get_env(:wanderer_app, :fork_readiness_processes, @default_processes)

  # WandererApp.Map.Manager -> :map_manager, WandererApp.Character.TrackerManager -> :character_tracker_manager
  defp process_key(module) do
    module
    |> Module.split()
    |> Enum.drop(1)
    |> Enum.map_join("_", &Macro.underscore/1)
    |> String.to_atom()
  end
end
