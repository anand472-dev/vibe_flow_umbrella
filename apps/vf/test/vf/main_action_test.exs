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

  setup do
    name = :"interrupt_#{Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false)}"
    {:ok, name: name}
  end

  defp opts(name) do
    [
      cwd: Tmp.root(),
      env: %{},
      spool: {Spool, self()},
      policy: %Policy{values: %{}, sources: %{}},
      interrupt: name
    ]
  end

  # Runs the action and returns the exit code and what it wrote on standard error.
  defp run(name) do
    stderr =
      capture_io(:stderr, fn ->
        send(self(), {:code, Main.run_action(ReadOnly, ["status"], opts(name))})
      end)

    assert_received {:code, code}
    {code, stderr}
  end

  test "an action runs and exits 0 when no interrupt has been received", %{name: name} do
    start_supervised!({Vf.Interrupt, name: name, halt: fn _status -> :ok end})

    assert {0, ""} = run(name)
    assert_received :acted
  end

  test "an action interrupted before act exits 130 and does not act", %{name: name} do
    start_supervised!({Vf.Interrupt, name: name, halt: fn _status -> :ok end})
    assert Vf.Interrupt.interrupt(name) == :interrupted

    assert {130, _stderr} = run(name)
    refute_received :acted
  end
end
