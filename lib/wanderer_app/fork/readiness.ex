defmodule WandererApp.Fork.Readiness do
  @moduledoc """
  Says whether this node is ready to take traffic, for zero-downtime (blue/green)
  deploys: the deploy waits for it before switching traffic over, and the reverse
  proxy health-checks it (see `docs/fork/DEPLOYING.md`).

  Ready means:

  - the node is not draining (`drain/0`: the deploy calls it on the old node so
    the proxy moves traffic away before the node is stopped),
  - the database answers, and
  - on the first success only: the map and character managers run. The web
    endpoint starts before them, so a listening port alone is not enough. Once
    they have run, the answer no longer depends on them: `WandererApp.Map.Manager`
    is not restarted by its supervisor if it dies, and a node that keeps serving
    pages must not drop out of the proxy for it.
  """

  @db_timeout_ms 1_000
  @started_key {__MODULE__, :started}
  @draining_key {__MODULE__, :draining}

  @default_processes [WandererApp.Map.Manager, WandererApp.Character.TrackerManager]

  @type result :: :ok | {:error, term()}

  @doc """
  Runs every check. Returns `{:ok, checks}` when all pass, else `{:error, checks}`,
  where `checks` is a keyword list of `name => :ok | {:error, reason}`.
  """
  @spec check() :: {:ok | :error, keyword(result())}
  def check do
    result = evaluate(draining_check() ++ [{:database, database()}] ++ startup_checks())

    with {:ok, _} <- result, do: :persistent_term.put(@started_key, true)

    result
  end

  @doc """
  Marks this node as draining: from now on `check/0` fails, so the proxy stops
  sending it new requests. The deploy runs it on the old node before stopping it
  (`bin/wanderer_app rpc "WandererApp.Fork.Readiness.drain()"`). Only a restart undoes it.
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
    if :persistent_term.get(@draining_key, false), do: [draining: {:error, :draining}], else: []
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
