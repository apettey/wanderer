defmodule WandererApp.Fork.Admins do
  @moduledoc """
  Decides whether a user is a Wanderer admin.

  A user is an admin when either:

    * their user hash is listed in `WANDERER_ADMINS` (upstream behaviour), or
    * one of their linked EVE characters has its character ID listed in
      `WANDERER_ADMIN_CHARACTER_IDS`.

  Characters are only linked to a user by logging in through EVE SSO, so
  nobody else can claim a listed character. But the character ID does not
  change when a character is sold or transferred: the new owner gets admin as
  soon as they log in to Wanderer with it. Remove an ID before transferring
  that character.

  When neither list is configured, every logged-in user is an admin. This
  keeps the upstream default for single-user installs.
  """

  alias WandererApp.Env

  @spec admin?(map() | nil) :: boolean()
  def admin?(nil), do: false

  def admin?(user) do
    admins = Env.admins()
    admin_character_ids = Env.admin_character_ids()

    cond do
      Enum.empty?(admins) and Enum.empty?(admin_character_ids) -> true
      Map.get(user, :hash) in admins -> true
      has_admin_character?(user, admin_character_ids) -> true
      true -> false
    end
  end

  @spec role(map() | nil) :: :admin | :user
  def role(user), do: if(admin?(user), do: :admin, else: :user)

  @doc """
  True when admins are chosen by EVE character (`WANDERER_ADMIN_CHARACTER_IDS` is set).
  """
  @spec character_admins_enabled?() :: boolean()
  def character_admins_enabled?, do: Env.admin_character_ids() != []

  @doc """
  The user that owns the first listed admin character that has logged in to
  Wanderer before, with its characters loaded. Used by the password fallback
  when ESI is down: it only reads the database, never ESI.
  """
  @spec fallback_admin_user() :: {:ok, map()} | {:error, :no_admin_character}
  def fallback_admin_user do
    Env.admin_character_ids()
    |> Enum.find_value({:error, :no_admin_character}, fn eve_id ->
      with {:ok, %{user_id: user_id, deleted: false}} when not is_nil(user_id) <-
             WandererApp.Api.Character.by_eve_id(eve_id),
           {:ok, user} <- WandererApp.Api.User.by_id(user_id, load: :characters) do
        {:ok, user}
      else
        _ -> nil
      end
    end)
  end

  defp has_admin_character?(_user, []), do: false

  defp has_admin_character?(user, admin_character_ids) do
    case Map.get(user, :characters) do
      characters when is_list(characters) ->
        Enum.any?(characters, fn character ->
          Map.get(character, :deleted) != true and
            to_string(Map.get(character, :eve_id)) in admin_character_ids
        end)

      _ ->
        false
    end
  end
end
