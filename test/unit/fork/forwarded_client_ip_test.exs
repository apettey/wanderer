defmodule WandererAppWeb.Fork.ForwardedClientIpTest do
  use ExUnit.Case, async: false

  import Plug.Test
  import Plug.Conn

  alias WandererApp.Audit.RequestContext
  alias WandererApp.Fork.TrustedProxies
  alias WandererAppWeb.Fork.ForwardedClientIp

  setup do
    previous = Application.get_env(:wanderer_app, :trusted_proxies)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:wanderer_app, :trusted_proxies, previous),
        else: Application.delete_env(:wanderer_app, :trusted_proxies)
    end)

    :ok
  end

  defp trust(value) do
    {:ok, cidrs} = TrustedProxies.parse(value)
    Application.put_env(:wanderer_app, :trusted_proxies, cidrs)
  end

  defp request(remote_ip, forwarded_for) do
    conn(:get, "/admin")
    |> Map.put(:remote_ip, remote_ip)
    |> put_req_header("x-forwarded-for", forwarded_for)
    |> ForwardedClientIp.call(ForwardedClientIp.init([]))
  end

  test "unset: the connection is left alone (upstream behaviour)" do
    Application.delete_env(:wanderer_app, :trusted_proxies)
    conn = request({10, 10, 1, 1}, "203.0.113.9")

    assert conn.remote_ip == {10, 10, 1, 1}
    assert RequestContext.get_ip_address(conn) == "10.10.1.1"
  end

  test "from a trusted proxy: remote_ip, and so audit logs, get the client's address" do
    trust("10.10.0.0/16")
    conn = request({10, 10, 1, 1}, "1.2.3.4, 203.0.113.9")

    assert conn.remote_ip == {203, 0, 113, 9}
    assert RequestContext.get_ip_address(conn) == "203.0.113.9"
  end

  test "from anywhere else: X-Forwarded-For is ignored" do
    trust("10.10.0.0/16")
    conn = request({198, 51, 100, 7}, "203.0.113.9")

    assert conn.remote_ip == {198, 51, 100, 7}
  end
end
