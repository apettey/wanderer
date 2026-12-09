defmodule WandererAppWeb.Fork.AdminAccessTest do
  use WandererAppWeb.ConnCase, async: false

  alias WandererApp.Fork.Admins
  alias WandererAppWeb.Factory
  alias WandererAppWeb.Fork.{AdminAccess, AdminFallbackSession}

  @env_keys [
    :admins,
    :admin_character_ids,
    :admin_username,
    :admin_password,
    :fork_esi_available
  ]

  setup do
    previous = Map.new(@env_keys, &{&1, Application.get_env(:wanderer_app, &1)})

    on_exit(fn ->
      Enum.each(previous, fn
        {key, nil} -> Application.delete_env(:wanderer_app, key)
        {key, value} -> Application.put_env(:wanderer_app, key, value)
      end)
    end)

    put_env(admins: [], admin_username: "admin", admin_password: "secret")
    :ok
  end

  defp put_env(pairs),
    do: Enum.each(pairs, fn {k, v} -> Application.put_env(:wanderer_app, k, v) end)

  # Each test uses its own client IP, so the failure counter starts at zero
  defp request(session \\ %{}, auth \\ nil) do
    conn =
      Phoenix.ConnTest.build_conn()
      |> Map.put(:remote_ip, {10, 9, :rand.uniform(250), :rand.uniform(250)})
      |> Plug.Test.init_test_session(session)

    if auth,
      do:
        Plug.Conn.put_req_header(
          conn,
          "authorization",
          Plug.BasicAuth.encode_basic_auth(elem(auth, 0), elem(auth, 1))
        ),
      else: conn
  end

  defp call(conn), do: AdminAccess.call(conn, AdminAccess.init([]))

  defp admin_user(eve_id) do
    user = Factory.insert(:user)
    Factory.insert(:character, %{user_id: user.id, eve_id: eve_id})
    user
  end

  describe "WANDERER_ADMIN_CHARACTER_IDS unset (upstream behaviour)" do
    test "asks for the password when one is set" do
      put_env(admin_character_ids: [], fork_esi_available: true)
      conn = call(request())
      assert conn.halted
      assert conn.status == 401
    end

    test "passes when no password is set" do
      put_env(admin_character_ids: [], admin_password: nil, fork_esi_available: false)
      refute call(request()).halted
    end
  end

  describe "ESI available" do
    test "no password: admin is decided by the character (on_mount)" do
      put_env(admin_character_ids: ["1899648001"], fork_esi_available: true)
      conn = call(request())
      refute conn.halted
      assert Plug.Conn.get_session(conn, :user_id) == nil
    end
  end

  describe "ESI down" do
    setup do
      put_env(admin_character_ids: ["1899648001"], fork_esi_available: false)
      :ok
    end

    test "a user already signed in as an admin goes straight in" do
      user = admin_user("1899648001")
      conn = call(request(%{user_id: user.id}))
      refute conn.halted
      assert Plug.Conn.get_session(conn, AdminAccess.session_key()) == nil
    end

    test "a signed-in non-admin is asked for the password" do
      user = Factory.insert(:user)
      Factory.insert(:character, %{user_id: user.id})
      conn = call(request(%{user_id: user.id}))
      assert conn.halted
      assert conn.status == 401
    end

    test "the right password signs in as the admin character's account" do
      user = admin_user("1899648001")
      conn = call(request(%{}, {"admin", "secret"}))
      refute conn.halted
      assert Plug.Conn.get_session(conn, :user_id) == user.id
      assert is_integer(Plug.Conn.get_session(conn, AdminAccess.session_key()))
    end

    test "the right password with no admin character in the database is a 503" do
      conn = call(request(%{}, {"admin", "secret"}))
      assert conn.halted
      assert conn.status == 503
    end

    test "a wrong password is refused" do
      admin_user("1899648001")
      conn = call(request(%{}, {"admin", "wrong"}))
      assert conn.halted
      assert conn.status == 401
      assert Plug.Conn.get_session(conn, :user_id) == nil
    end

    test "after 10 wrong passwords from one IP, even the right one gets a 429" do
      admin_user("1899648001")
      ip = {10, 8, 1, :rand.uniform(250)}
      attempt = fn auth -> request(%{}, auth) |> Map.put(:remote_ip, ip) |> call() end

      for _ <- 1..10, do: assert(attempt.({"admin", "wrong"}).status == 401)
      assert attempt.({"admin", "secret"}).status == 429
    end

    test "the first prompt (no credentials sent) is not counted as a failure" do
      admin_user("1899648001")
      ip = {10, 7, 1, :rand.uniform(250)}
      for _ <- 1..12, do: request() |> Map.put(:remote_ip, ip) |> call()
      conn = request(%{}, {"admin", "secret"}) |> Map.put(:remote_ip, ip) |> call()
      refute conn.halted
    end

    test "without a password there is no fallback (on_mount decides)" do
      put_env(admin_password: nil)
      conn = call(request())
      refute conn.halted
      assert Plug.Conn.get_session(conn, :user_id) == nil
    end
  end

  describe "Admins.fallback_admin_user/0" do
    test "uses the first listed character that exists" do
      user = admin_user("2000000002")
      put_env(admin_character_ids: ["2000000001", "2000000002"])
      assert {:ok, found} = Admins.fallback_admin_user()
      assert found.id == user.id
    end

    test "no listed character in the database" do
      put_env(admin_character_ids: ["2000000003"])
      assert {:error, :no_admin_character} = Admins.fallback_admin_user()
    end

    test "a character without a user does not count" do
      Factory.insert(:character, %{eve_id: "2000000004"})
      put_env(admin_character_ids: ["2000000004"])
      assert {:error, :no_admin_character} = Admins.fallback_admin_user()
    end
  end

  describe "AdminFallbackSession" do
    defp fallback_session,
      do: %{user_id: "u1", fork_admin_fallback_at: System.system_time(:second)}

    defp at(conn, path), do: %{conn | request_path: path}

    test "expired?/3" do
      assert AdminFallbackSession.expired?(1_000, 1_010, true)
      refute AdminFallbackSession.expired?(1_000, 1_010, false)
      assert AdminFallbackSession.expired?(1_000, 1_000 + 3600, false)
      assert AdminFallbackSession.expired?("garbage", 1_010, false)
    end

    test "admin_path?/1" do
      assert AdminFallbackSession.admin_path?("/admin")
      assert AdminFallbackSession.admin_path?("/admin/errors")
      refute AdminFallbackSession.admin_path?("/administrator")
      refute AdminFallbackSession.admin_path?("/characters")
    end

    test "signs a fallback session out once ESI is back" do
      put_env(fork_esi_available: true)
      conn = request(fallback_session()) |> at("/admin") |> AdminFallbackSession.call([])
      assert Plug.Conn.get_session(conn, :user_id) == nil
    end

    test "keeps a fresh fallback session on /admin while ESI is down" do
      put_env(fork_esi_available: false)
      conn = request(fallback_session()) |> at("/admin/maps") |> AdminFallbackSession.call([])
      assert Plug.Conn.get_session(conn, :user_id) == "u1"
    end

    for path <- ["/characters", "/auth/eve", "/auth/eve/callback", "/", "/maps"] do
      test "ends a fallback session outside /admin (#{path}), even while ESI is down" do
        put_env(fork_esi_available: false)
        conn = request(fallback_session()) |> at(unquote(path)) |> AdminFallbackSession.call([])
        assert Plug.Conn.get_session(conn, :user_id) == nil
        assert Plug.Conn.get_session(conn, :fork_admin_fallback_at) == nil
      end
    end

    test "leaves normal sessions alone" do
      put_env(fork_esi_available: true)
      conn = request(%{user_id: "u1"}) |> at("/characters") |> AdminFallbackSession.call([])
      assert Plug.Conn.get_session(conn, :user_id) == "u1"
    end
  end
end
