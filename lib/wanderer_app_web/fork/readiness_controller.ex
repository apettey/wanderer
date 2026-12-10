defmodule WandererAppWeb.Fork.ReadinessController do
  @moduledoc """
  `GET /api/fork/ready`: 200 when this node can take traffic, 503 when not
  (see `WandererApp.Fork.Readiness`). Public and unauthenticated, like any load
  balancer check: the body names failed checks only, never error details.
  """

  use WandererAppWeb, :controller

  alias WandererApp.Fork.Readiness

  def show(conn, _params) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    case Readiness.check() do
      {:ok, _checks} ->
        json(conn, %{status: "ready"})

      {:error, checks} ->
        conn
        |> put_status(:service_unavailable)
        |> json(%{status: "not_ready", failed: Readiness.failed(checks)})
    end
  end
end
