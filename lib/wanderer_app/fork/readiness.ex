defmodule WandererApp.Fork.Readiness do
  @moduledoc """
  Says whether this node is ready to take traffic, for zero-downtime (blue/green)
  deploys: the deploy waits for it before switching traffic over, and the reverse
  proxy health-checks it (see `docs/fork/DEPLOYING.md`).

  Ready means the database answers and the processes that serve maps are running.
  The supervision tree starts the web endpoint before the map and character
  managers, so a listening port alone is not enough.
  """

  @db_timeout_ms 2_000

  @default_processes [WandererApp.Map.Manager, WandererApp.Character.TrackerManager]

  @type result :: :ok | {:error, term()}

  @doc """
  Runs every check. Returns `{:ok, checks}` when all pass, else `{:error, checks}`,
  where `checks` is a keyword list of `name => :ok | {:error, reason}`.
  """
  @spec check() :: {:ok | :error, keyword(result())}
  def check do
    [{:database, database()} | Enum.map(processes(), &{process_key(&1), process(&1)})]
    |> evaluate()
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
