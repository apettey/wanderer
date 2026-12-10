defmodule WandererApp.Fork.ReadinessTest do
  use WandererAppWeb.ConnCase, async: false

  alias WandererApp.Fork.Readiness

  describe "evaluate/1" do
    test "all checks passing is ready" do
      assert {:ok, _} = Readiness.evaluate(database: :ok, map_manager: :ok)
    end

    test "any failing check is not ready" do
      assert {:error, _} = Readiness.evaluate(database: :ok, map_manager: {:error, :not_running})
    end
  end

  describe "failed/1" do
    test "lists only the names of failed checks, without reasons" do
      checks = [
        database: {:error, %{secret: "detail"}},
        map_manager: :ok,
        tracker_manager: {:error, :x}
      ]

      assert Readiness.failed(checks) == ["database", "tracker_manager"]
    end
  end

  describe "process/1" do
    test "a registered, live process is ok" do
      name = :"readiness_test_#{System.unique_integer([:positive])}"
      pid = spawn(fn -> receive do: (:stop -> :ok) end)
      Process.register(pid, name)
      assert Readiness.process(name) == :ok
      send(pid, :stop)
    end

    test "an unregistered name is not running" do
      assert Readiness.process(:readiness_test_nobody_here) == {:error, :not_running}
    end
  end

  describe "GET /api/fork/ready" do
    setup do
      previous = Application.get_env(:wanderer_app, :fork_readiness_processes)
      Readiness.reset()

      on_exit(fn ->
        Readiness.reset()

        if previous == nil,
          do: Application.delete_env(:wanderer_app, :fork_readiness_processes),
          else: Application.put_env(:wanderer_app, :fork_readiness_processes, previous)
      end)
    end

    test "200 when the database answers and the required processes run", %{conn: conn} do
      Application.put_env(:wanderer_app, :fork_readiness_processes, [])

      conn = get(conn, "/api/fork/ready")

      assert json_response(conn, 200) == %{"status" => "ready"}
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "503 naming the failed check when a required process is missing", %{conn: conn} do
      Application.put_env(:wanderer_app, :fork_readiness_processes, [
        WandererApp.Fork.NoSuchProcess
      ])

      conn = get(conn, "/api/fork/ready")

      assert json_response(conn, 503) == %{
               "status" => "not_ready",
               "failed" => ["fork_no_such_process"]
             }
    end

    test "after the first success, a missing manager no longer fails it", %{conn: conn} do
      Application.put_env(:wanderer_app, :fork_readiness_processes, [])
      assert json_response(get(conn, "/api/fork/ready"), 200)

      Application.put_env(:wanderer_app, :fork_readiness_processes, [
        WandererApp.Fork.NoSuchProcess
      ])

      assert json_response(get(build_conn(), "/api/fork/ready"), 200) == %{"status" => "ready"}
    end

    test "503 once draining, even after a success", %{conn: conn} do
      Application.put_env(:wanderer_app, :fork_readiness_processes, [])
      assert json_response(get(conn, "/api/fork/ready"), 200)

      :ok = Readiness.drain()

      assert json_response(get(build_conn(), "/api/fork/ready"), 503) == %{
               "status" => "not_ready",
               "failed" => ["draining"]
             }
    end
  end
end
