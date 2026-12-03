defmodule Vf.CLI.Debug.EventTest do
  # Not async: the run captures standard error, which is one device shared by the whole VM.
  use ExUnit.Case

  import Vf.CLI.TestSupport

  alias Vf.CLI.Debug.Event
  alias Vf.TestRepo

  setup do
    %{repo: TestRepo.copy(Path.join(tmp("debug"), "repo"))}
  end

  defp env, do: %{"HOME" => tmp("home"), "XDG_CONFIG_HOME" => tmp("xdg")}

  defp run(cwd, argv), do: run_action(Event, argv, cwd, env())

  test "records the debug event with its object, then the command, and prints the run's id", ctx do
    assert {0, out, ""} = run(ctx.repo, ["debug", "event", "--data", ~s({"step":"a","n":1})])

    assert_received {:batch, [%{kind: :trace}, debug, command]}
    assert debug.kind == :debug
    assert {:debug, %{fields: %{"step" => "a", "n" => 1}}} = debug.data
    assert {:command, %{result: :pass, exit_code: 0}} = command.data

    # The printed id is the run's event id, the one the command event carries.
    assert out == command.id <> "\n"
  end

  test "the command event records the argv with the data redacted", ctx do
    assert {0, _out, ""} = run(ctx.repo, ["debug", "event", "--data", ~s({"secret":"x"})])

    assert_received {:batch, [_trace, _debug, command]}

    assert {:command, %{command: ["vf", "debug", "event", "--data", "<redacted>"]}} =
             command.data
  end

  test "runs outside a repository too, with no repository on its record", _ctx do
    outside = tmp("outside")

    assert {0, _out, ""} = run(outside, ["debug", "event", "--data", "{}"])

    assert_received {:batch, [%{kind: :trace}, %{kind: :debug, data: {:debug, debug}}, command]}
    assert debug.fields == %{}
    assert command.repo == nil
  end

  test "a missing --data is a usage error, and nothing is recorded", ctx do
    usage = "vf debug event: usage: debug event --data JSON-OBJECT\n"

    for argv <- [["debug"], ["debug", "event"], ["debug", "event", "--data"], ["debug", "x"]] do
      assert run(ctx.repo, argv) == {2, "", usage}, inspect(argv)
    end

    refute_received {:batch, _batch}
  end

  test "a --data that is not a JSON object is a usage error, and nothing is recorded", ctx do
    message = "vf debug event: --data takes a JSON object\n"

    for json <- ["[1]", "\"text\"", "12", "not json", ""] do
      assert run(ctx.repo, ["debug", "event", "--data", json]) == {2, "", message}, inspect(json)
    end

    refute_received {:batch, _batch}
  end

  test "arguments after the object are a usage error, and nothing is recorded", ctx do
    assert {2, "", "vf debug event: usage: debug event --data JSON-OBJECT\n"} =
             run(ctx.repo, ["debug", "event", "--data", "{}", "extra"])

    refute_received {:batch, _batch}
  end
end
