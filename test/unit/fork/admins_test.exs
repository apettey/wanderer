defmodule WandererApp.Fork.AdminsTest do
  use ExUnit.Case, async: false

  alias WandererApp.Fork.Admins

  setup do
    previous_admins = Application.get_env(:wanderer_app, :admins)
    previous_character_ids = Application.get_env(:wanderer_app, :admin_character_ids)

    on_exit(fn ->
      restore(:admins, previous_admins)
      restore(:admin_character_ids, previous_character_ids)
    end)

    :ok
  end

  defp restore(key, nil), do: Application.delete_env(:wanderer_app, key)
  defp restore(key, value), do: Application.put_env(:wanderer_app, key, value)

  defp configure(admins, character_ids) do
    Application.put_env(:wanderer_app, :admins, admins)
    Application.put_env(:wanderer_app, :admin_character_ids, character_ids)
  end

  defp user(hash, eve_ids, opts \\ []) do
    deleted = Keyword.get(opts, :deleted, false)

    %{
      hash: hash,
      characters: Enum.map(eve_ids, &%{eve_id: &1, deleted: deleted})
    }
  end

  test "nil user is never admin" do
    configure([], [])
    refute Admins.admin?(nil)
  end

  test "everyone is admin when no lists are configured (upstream default)" do
    configure([], [])
    assert Admins.role(user("h1", ["100"])) == :admin
  end

  test "user with a listed character ID is admin" do
    configure([], ["100", "200"])
    assert Admins.role(user("h1", ["300", "200"])) == :admin
  end

  test "user without a listed character ID is not admin" do
    configure([], ["100"])
    assert Admins.role(user("h1", ["300"])) == :user
  end

  test "deleted characters do not grant admin" do
    configure([], ["100"])
    refute Admins.admin?(user("h1", ["100"], deleted: true))
  end

  test "WANDERER_ADMINS hashes still work alongside character IDs" do
    configure(["h1"], ["100"])
    assert Admins.admin?(user("h1", ["300"]))
    refute Admins.admin?(user("h2", ["300"]))
  end

  test "characters that are not loaded do not grant admin" do
    configure([], ["100"])
    refute Admins.admin?(%{hash: "h1", characters: %Ash.NotLoaded{}})
  end
end
