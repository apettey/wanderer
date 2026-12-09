defmodule WandererAppWeb.Fork.ForwardedClientIp do
  @moduledoc """
  Sets `conn.remote_ip` to the real client's address when the request comes
  through a proxy listed in `WANDERER_TRUSTED_PROXIES` (see
  `WandererApp.Fork.TrustedProxies`). The first plug in the endpoint, so rate
  limits, the `/admin` password-fallback throttle and audit logs all see it.

  Without the setting it does nothing (upstream behaviour: the address of
  whatever connected, which behind a proxy is the proxy).
  """

  @behaviour Plug

  alias WandererApp.Fork.TrustedProxies

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    case WandererApp.Env.trusted_proxies() do
      [] ->
        conn

      cidrs ->
        forwarded_for = Plug.Conn.get_req_header(conn, "x-forwarded-for")
        %{conn | remote_ip: TrustedProxies.client_ip(conn.remote_ip, forwarded_for, cidrs)}
    end
  end
end
