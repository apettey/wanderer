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

  describe "WandererAppWeb.Fork.RequestLog.level/1" do
    test "the readiness probe is not logged, everything else is at :info" do
      alias WandererAppWeb.Fork.RequestLog

      assert RequestLog.level(Plug.Test.conn(:get, "/api/fork/ready")) == false
      assert RequestLog.level(Plug.Test.conn(:get, "/api/fork/ready?scope=proxy")) == false
      assert RequestLog.level(Plug.Test.conn(:get, "/api/maps")) == :info
      assert RequestLog.level(Plug.Test.conn(:get, "/")) == :info
    end
  end

  describe "drain_file?/1" do
    @tag :tmp_dir
    test "a drain file written during this boot counts, a missing one does not", %{tmp_dir: dir} do
      path = Path.join(dir, "wanderer.drain")
      refute Readiness.drain_file?(path)

      File.touch!(path)
      assert Readiness.drain_file?(path)
    end

    @tag :tmp_dir
    test "a drain file older than this boot is ignored", %{tmp_dir: dir} do
      path = Path.join(dir, "wanderer.drain")
      File.touch!(path, System.os_time(:second) - 10 * 365 * 24 * 3600)
      refute Readiness.drain_file?(path)
    end
  end

  describe "GET /api/fork/ready" do
    setup do
      env_keys = [:fork_readiness_processes, :fork_drain_file]
      previous = Map.new(env_keys, &{&1, Application.get_env(:wanderer_app, &1)})
      Readiness.reset()

      on_exit(fn ->
        Readiness.reset()

        for {key, value} <- previous do
          if value == nil,
            do: Application.delete_env(:wanderer_app, key),
            else: Application.put_env(:wanderer_app, key, value)
        end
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

    @tag :tmp_dir
    test "503 once the drain file exists", %{conn: conn, tmp_dir: dir} do
      path = Path.join(dir, "wanderer.drain")
      Application.put_env(:wanderer_app, :fork_drain_file, path)
      Application.put_env(:wanderer_app, :fork_readiness_processes, [])
      assert json_response(get(conn, "/api/fork/ready"), 200)

      File.touch!(path)

      assert %{"failed" => ["draining"]} =
               json_response(get(build_conn(), "/api/fork/ready"), 503)

      assert %{"failed" => ["draining"]} =
               json_response(get(build_conn(), "/api/fork/ready?scope=proxy"), 503)
    end

    test "proxy scope runs the full check until it has passed once", %{conn: conn} do
      Application.put_env(:wanderer_app, :fork_readiness_processes, [
        WandererApp.Fork.NoSuchProcess
      ])

      assert json_response(get(conn, "/api/fork/ready?scope=proxy"), 503) == %{
               "status" => "not_ready",
               "failed" => ["fork_no_such_process"]
             }

      Application.put_env(:wanderer_app, :fork_readiness_processes, [])

      # No earlier full request: the proxy probe alone gets the node going.
      assert json_response(get(build_conn(), "/api/fork/ready?scope=proxy"), 200)
    end
  end
end
