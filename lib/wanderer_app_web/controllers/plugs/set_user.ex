defmodule WandererAppWeb.Plugs.SetUser do
  @moduledoc false

  import Plug.Conn

  alias WandererApp.Api.User

  def init(opts), do: opts

  def call(conn, _opts) do
    user_id = get_session(conn, :user_id)

    case _load_user(user_id) do
      nil ->
        conn
        |> assign(:current_user, nil)
        |> assign(:current_user_role, :none)

      user ->
        user_role = WandererApp.Fork.Admins.role(user)

        conn
        |> assign(:current_user, user)
        |> assign(:current_user_role, user_role)
    end
  end

  defp _load_user(nil), do: nil

  defp _load_user(user_id) do
    case User.by_id(user_id, load: :characters) do
      {:ok, user} -> user
      {:error, _} -> nil
    end
  end
end
