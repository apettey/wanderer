defmodule WandererApp.Fork.TrustedProxiesTest do
  use ExUnit.Case, async: true

  alias WandererApp.Fork.TrustedProxies

  defp cidrs(value) do
    {:ok, cidrs} = TrustedProxies.parse(value)
    cidrs
  end

  describe "parse/1" do
    test "unset or empty means no trusted proxies" do
      assert TrustedProxies.parse(nil) == {:ok, []}
      assert TrustedProxies.parse("") == {:ok, []}
      assert TrustedProxies.parse(" , ") == {:ok, []}
    end

    test "reads IPv4 and IPv6 addresses and ranges, ignoring spaces" do
      assert {:ok, [_, _, _, _]} =
               TrustedProxies.parse(" 10.10.0.0/16, 192.168.1.5 ,fd00::/8,::1")
    end

    test "masks host bits off a range" do
      assert cidrs("10.10.1.20/16") == cidrs("10.10.0.0/16")
    end

    test "IPv4-mapped entries are read as IPv4" do
      assert cidrs("::ffff:172.18.0.2") == cidrs("172.18.0.2")
      assert cidrs("::ffff:172.18.0.0/112") == cidrs("172.18.0.0/16")
      assert cidrs("::ffff:0:0/96") == cidrs("0.0.0.0/0")
      assert TrustedProxies.trusted?({172, 18, 0, 2}, cidrs("::ffff:172.18.0.2"))

      assert TrustedProxies.trusted?(
               {0, 0, 0, 0, 0, 0xFFFF, 0xAC12, 2},
               cidrs("::ffff:172.18.0.0/112")
             )
    end

    test "names the first invalid entry" do
      for bad <- [
            "10.0.0.0/33",
            "::/129",
            "10.0.0.0/",
            "10.0.0.0/-1",
            "10.0.0.0/8/8",
            "10.1",
            "example.com",
            "10.0.0.256",
            "10.0.0.0/ 8"
          ] do
        assert TrustedProxies.parse("10.0.0.1, #{bad}") == {:error, bad}, bad
      end
    end
  end

  describe "trusted?/2" do
    test "matches addresses inside the ranges only" do
      trusted = cidrs("10.10.0.0/16, 2001:db8::/32, 192.168.1.5")

      assert TrustedProxies.trusted?({10, 10, 255, 1}, trusted)
      refute TrustedProxies.trusted?({10, 11, 0, 1}, trusted)
      assert TrustedProxies.trusted?({192, 168, 1, 5}, trusted)
      refute TrustedProxies.trusted?({192, 168, 1, 6}, trusted)
      assert TrustedProxies.trusted?({0x2001, 0xDB8, 0, 0, 0, 0, 0, 1}, trusted)
      refute TrustedProxies.trusted?({0x2001, 0xDB9, 0, 0, 0, 0, 0, 1}, trusted)
    end

    test "IPv4 ranges don't match IPv6 addresses with the same bits" do
      refute TrustedProxies.trusted?({0, 0, 0, 0, 0, 0, 0x0A0A, 1}, cidrs("10.10.0.0/16"))
    end

    test "IPv4-mapped IPv6 addresses count as IPv4" do
      assert TrustedProxies.trusted?({0, 0, 0, 0, 0, 0xFFFF, 0x0A0A, 1}, cidrs("10.10.0.0/16"))
    end

    test "/0 matches everything of that family" do
      assert TrustedProxies.trusted?({203, 0, 113, 9}, cidrs("0.0.0.0/0"))
      refute TrustedProxies.trusted?({0, 0, 0, 0, 0, 0, 0, 1}, cidrs("0.0.0.0/0"))
    end
  end

  describe "client_ip/3" do
    @proxies "10.10.0.0/16"
    @proxy {10, 10, 1, 1}

    test "no trusted proxies: the connection's address, X-Forwarded-For ignored" do
      assert TrustedProxies.client_ip(@proxy, ["203.0.113.9"], []) == @proxy
    end

    test "connection not from a trusted proxy: its own address, so clients can't spoof" do
      client = {198, 51, 100, 7}
      assert TrustedProxies.client_ip(client, ["203.0.113.9"], cidrs(@proxies)) == client
    end

    test "from a trusted proxy: the right-most untrusted entry" do
      assert TrustedProxies.client_ip(@proxy, ["203.0.113.9"], cidrs(@proxies)) ==
               {203, 0, 113, 9}

      # A client-sent X-Forwarded-For is to the left of what the proxy appended
      assert TrustedProxies.client_ip(
               @proxy,
               ["1.2.3.4, 203.0.113.9, 10.10.2.2"],
               cidrs(@proxies)
             ) == {203, 0, 113, 9}
    end

    test "several X-Forwarded-For headers are read as one list, in order" do
      assert TrustedProxies.client_ip(@proxy, ["1.2.3.4", "203.0.113.9"], cidrs(@proxies)) ==
               {203, 0, 113, 9}
    end

    test "IPv6 clients" do
      assert TrustedProxies.client_ip(@proxy, [" 2001:db8::1 "], cidrs(@proxies)) ==
               {0x2001, 0xDB8, 0, 0, 0, 0, 0, 1}
    end

    test "IPv4-mapped entries come back as IPv4" do
      assert TrustedProxies.client_ip(@proxy, ["::ffff:203.0.113.9"], cidrs(@proxies)) ==
               {203, 0, 113, 9}
    end

    test "every entry trusted: the left-most" do
      assert TrustedProxies.client_ip(@proxy, ["10.10.3.3, 10.10.2.2"], cidrs(@proxies)) ==
               {10, 10, 3, 3}
    end

    test "no X-Forwarded-For: the proxy's address" do
      assert TrustedProxies.client_ip(@proxy, [], cidrs(@proxies)) == @proxy
    end

    test "a garbage entry stops the walk at the last address found" do
      assert TrustedProxies.client_ip(@proxy, ["203.0.113.9, unknown"], cidrs(@proxies)) ==
               @proxy

      assert TrustedProxies.client_ip(@proxy, ["garbage, 10.10.2.2"], cidrs(@proxies)) ==
               {10, 10, 2, 2}

      assert TrustedProxies.client_ip(@proxy, ["garbage, 203.0.113.9"], cidrs(@proxies)) ==
               {203, 0, 113, 9}
    end
  end
end
