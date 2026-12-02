defmodule Vf.Forge.AccessTest do
  use ExUnit.Case, async: true

  alias Vf.Forge.Access

  defp handlers(log) do
    %{
      api: fn ->
        send(log, :api)
        {:api_ran}
      end,
      wrapper: fn ->
        send(log, :wrapper)
        {:wrapper_ran}
      end
    }
  end

  defp transports(map), do: fn command -> Map.fetch!(map, command) end

  test "the command key wins over the global value" do
    # vf_config resolves forge.transport.<command> before forge.transport; divert takes that result.
    transport_for = transports(%{"release" => :api, "status" => :wrapper})

    assert Access.divert("release", transport_for, :release_exists, handlers(self())) == {:api_ran}
    assert_received :api
  end

  test "the global value is used when the command has no key" do
    transport_for = fn _command -> :api end

    assert Access.divert("log", transport_for, :create_release, handlers(self())) == {:api_ran}
  end

  test "the wrapper runs a git-level call" do
    transport_for = fn _command -> :wrapper end

    assert Access.divert("log", transport_for, :flavour, handlers(self())) == {:wrapper_ran}
    assert_received :wrapper
  end

  test "the wrapper refuses a non-git call, and the message names the command key" do
    transport_for = fn _command -> :wrapper end

    assert {:error, {:not_available, message}} =
             Access.divert("release", transport_for, :create_release, handlers(self()))

    assert message =~ "forge.transport.release"
    assert message =~ "api or cli"
    refute_received :wrapper
  end

  test "the cli transport is not built and is refused, never replaced" do
    transport_for = fn _command -> :cli end

    assert Access.divert("log", transport_for, :flavour, handlers(self())) ==
             {:error, {:not_available, "the cli transport is not built in this build"}}

    refute_received :api
    refute_received :wrapper
  end

  test "an adapter with no handler for the transport is not available" do
    transport_for = fn _command -> :api end

    assert Access.divert("log", transport_for, :release_exists, %{wrapper: fn -> :x end}) ==
             {:error, {:not_available, "no api implementation for release_exists"}}
  end

  test "git_level? names the four git-level operations" do
    for op <- [:notes_fetch_refspec, :flavour, :repo, :capabilities], do: assert(Access.git_level?(op))
    refute Access.git_level?(:create_release)
  end

  test "the command must be a string and the transport function must take one argument" do
    transport_for = fn _ -> :api end
    not_a_command = Process.get(:vf_repo_test_command, :log)

    assert_raise FunctionClauseError, fn -> Access.divert(not_a_command, transport_for, :flavour, %{}) end
  end
end
