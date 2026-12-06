defmodule Vf.MainActionTest do
  # async: false, because capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false
  alias Vf.TestRepo.Tmp

  import ExUnit.CaptureIO

  alias Vf.Config.Policy
  alias Vf.Main

  defmodule Spool do
    @moduledoc false
    @behaviour Vf.Pipeline.Spool

    @impl true
    def write_batch(pid, batch) do
      send(pid, {:batch, batch})
      :ok
    end
  end

  defmodule ReadOnly do
    @moduledoc false
    @behaviour Vf.Pipeline.Action

    @impl true
    def name, do: "status"

    @impl true
    def needs, do: :no_repo

    @impl true
    def mutation, do: nil

    @impl true
    def preflight(cx), do: {:ok, cx}

    @impl true
    def act(cx) do
      send(self(), :acted)
      {:ok, :pass, cx}
    end
  end

  defp opts do
    [
      cwd: Tmp.root(),
      env: %{},
      spool: {Spool, self()},
      policy: %Policy{values: %{}, sources: %{}}
    ]
  end

  # Runs the action and returns the exit code and what it wrote on standard error.
  defp run do
    stderr =
      capture_io(:stderr, fn ->
        send(self(), {:code, Main.run_action(ReadOnly, ["status"], opts())})
      end)

    assert_received {:code, code}
    {code, stderr}
  end

  test "an action runs and exits 0" do
    assert {0, ""} = run()
    assert_received :acted
  end
end
