defmodule WandererAppWeb.Fork.RequestLog do
  @moduledoc """
  Log level for the endpoint's request log (`Plug.Telemetry`'s `:log` option):
  nothing for the readiness probe (`GET /api/fork/ready`, polled every few
  seconds by the container health check and the reverse proxy), `:info` (the
  upstream default) for everything else.
  """

  @spec level(Plug.Conn.t()) :: false | :info
  def level(%Plug.Conn{path_info: ["api", "fork", "ready"]}), do: false
  def level(_conn), do: :info
end
