defmodule WandererApp.Fork.EsiHealthTest do
  use ExUnit.Case, async: true

  alias WandererApp.Fork.EsiHealth

  @five_minutes :timer.minutes(5)

  describe "classify/1" do
    test "a real server version means ESI is up" do
      assert EsiHealth.classify(%{server_version: "2345678", players: 20_000}) == :up
    end

    test "a real version with zero players (VIP / just restarted) is still up" do
      assert EsiHealth.classify(%{server_version: "2345678", players: 0}) == :up
    end

    test "the tracker's offline placeholder means down" do
      assert EsiHealth.classify(%{server_version: "0", players: 0}) == :down
    end

    test "daily downtime means down" do
      assert EsiHealth.classify(%{server_version: "downtime", players: 0}) == :down
    end

    test "anything unexpected means down" do
      assert EsiHealth.classify(%{}) == :down
      assert EsiHealth.classify(nil) == :down
    end
  end

  describe "available?/2" do
    test "up and recent" do
      assert EsiHealth.available?(%{status: :up, updated_at: 0, started_at: 0}, @five_minutes)
    end

    test "up but stale (no status for over five minutes)" do
      refute EsiHealth.available?(%{status: :up, updated_at: 0, started_at: 0}, @five_minutes + 1)
    end

    test "down" do
      refute EsiHealth.available?(%{status: :down, updated_at: 0, started_at: 0}, 1)
    end

    test "no status yet: available during start-up only" do
      assert EsiHealth.available?(%{status: :unknown, updated_at: 0, started_at: 0}, 1_000)

      refute EsiHealth.available?(
               %{status: :unknown, updated_at: 0, started_at: 0},
               @five_minutes + 1
             )
    end
  end

  test "available?/0 is true when the process is not running (tests, upstream behaviour)" do
    refute Process.whereis(EsiHealth)
    assert EsiHealth.available?()
  end
end
