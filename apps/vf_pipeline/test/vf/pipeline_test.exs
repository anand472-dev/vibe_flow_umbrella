defmodule Vf.PipelineTest do
  # async: false, because capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Vf.Config.Policy
  alias Vf.Pipeline
  alias Vf.Pipeline.{Cx, Emit, FakeAction, Reflog, TestSpool}
  alias Vf.Schema.{Envelope, Kinds}

  # A directory outside every repository, so no test reads the repository this umbrella lives in.
  setup do
    dir = Path.join(System.tmp_dir!(), "vf_pipeline_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  test "config warnings are printed on stderr before the action, and the exit code is unchanged",
       %{dir: dir} do
    stderr =
      capture_io(:stderr, fn ->
        FakeAction.put(name: "status", needs: :no_repo, mutation: nil)
        opts = Keyword.merge(base(dir), warnings: ["unknown key foo.bar is ignored"])
        assert Pipeline.run(FakeAction, ["status"], opts) == 0
      end)

    assert stderr =~ "WARN unknown key foo.bar is ignored\n"
  end

  test "a run that loads its own policy prints the warnings of that load, and not the caller's",
       %{
         dir: dir
       } do
    repo = Vf.TestRepo.copy(Path.join(dir, "repo"))
    Vf.TestRepo.git!(repo, ["config", "--local", "vf.nosuch", "1"])
    FakeAction.put(name: "status", needs: :repo_optional, mutation: nil)

    stderr =
      capture_io(:stderr, fn ->
        opts = Keyword.merge(base(repo), policy: nil, warnings: ["from the caller"])
        assert Pipeline.run(FakeAction, ["status"], opts) == 0
      end)

    assert stderr == "WARN unknown key nosuch in the git config is ignored\n"
  end

  test "the action sees the arguments it was run with, through its context", %{dir: dir} do
    test = self()

    FakeAction.put(
      name: "start",
      needs: :no_repo,
      mutation: :commit,
      act: fn cx ->
        send(test, {:argv, cx.argv})
        {:ok, :pass, cx}
      end
    )

    assert Pipeline.run(FakeAction, ["start", "feature/x"], base(dir)) == 0
    assert_received {:argv, ["start", "feature/x"]}
  end

  test "the output the action says is printed on standard output when the run passes", %{dir: dir} do
    FakeAction.put(
      name: "status",
      needs: :no_repo,
      mutation: nil,
      act: fn cx ->
        {:ok, :pass, Cx.say(cx, "branch main\n")}
      end
    )

    stdout = capture_io(fn -> assert Pipeline.run(FakeAction, ["status"], base(dir)) == 0 end)
    assert stdout == "branch main\n"
  end

  test "a blocked run prints the output the action said, and exits with its code", %{dir: dir} do
    FakeAction.put(
      name: "status",
      needs: :no_repo,
      mutation: nil,
      act: fn cx ->
        {:ok, {:blocked, "dirty"}, Cx.say(cx, "branch main\n")}
      end
    )

    stdout =
      capture_io(fn ->
        capture_io(:stderr, fn -> assert Pipeline.run(FakeAction, ["status"], base(dir)) == 1 end)
      end)

    assert stdout == "branch main\n"
  end

  test "a run stopped before act prints nothing", %{dir: dir} do
    FakeAction.put(
      name: "status",
      needs: :no_repo,
      mutation: nil,
      preflight: fn _cx -> {:error, {:bad_input, "no message"}} end
    )

    stdout =
      capture_io(fn ->
        capture_io(:stderr, fn -> assert Pipeline.run(FakeAction, ["status"], base(dir)) == 2 end)
      end)

    assert stdout == ""

    FakeAction.put(
      name: "status",
      needs: :no_repo,
      mutation: nil,
      act: fn cx ->
        {:ok, :pass, Cx.say(cx, "branch main\n")}
      end
    )

    stdout =
      capture_io(fn ->
        capture_io(:stderr, fn ->
          opts = Keyword.put(base(dir), :interrupts, fn -> 1 end)
          assert Pipeline.run(FakeAction, ["status"], opts) == 130
        end)
      end)

    assert stdout == ""
  end

  test "a second interrupt during act still prints the output the action said", %{dir: dir} do
    FakeAction.put(
      needs: :no_repo,
      act: fn cx ->
        Process.put(:interrupts, 2)
        {:ok, :pass, Cx.say(cx, "branch main\n")}
      end
    )

    stdout =
      capture_io(fn ->
        capture_io(:stderr, fn ->
          assert Pipeline.run(
                   FakeAction,
                   ["commit"],
                   Keyword.put(base(dir), :interrupts, counter())
                 ) ==
                   130
        end)
      end)

    assert stdout == "branch main\n"
    refute_received {:batch, _}
  end

  test "a caller policy's warnings are printed once", %{dir: dir} do
    FakeAction.put(name: "status", needs: :no_repo, mutation: nil)
    opts = Keyword.put(base(dir), :warnings, ["unknown key foo.bar is ignored"])

    stderr = capture_io(:stderr, fn -> assert Pipeline.run(FakeAction, ["status"], opts) == 0 end)

    assert stderr == "WARN unknown key foo.bar is ignored\n"
  end

  defp run(dir, opts \\ []) do
    Pipeline.run(FakeAction, ["commit"], Keyword.merge(base(dir), opts))
  end

  defp base(dir) do
    [
      cwd: dir,
      env: %{},
      policy: policy(),
      spool: {TestSpool, TestSpool.handle()},
      machine: "sha256:0000000000000000",
      vf_version: "0.1.0"
    ]
  end

  defp policy(values \\ %{}), do: %Policy{values: values, sources: %{}}

  defp batch! do
    assert_received {:batch, batch}
    batch
  end

  defp messages, do: self() |> Process.info(:messages) |> elem(1)

  defp kinds(batch), do: Enum.map(batch, & &1.kind)

  defp command(batch), do: List.last(batch)

  defp payload(batch, kind) do
    batch |> Enum.find(&(&1.kind == kind)) |> Map.fetch!(:data) |> elem(1)
  end

  defp with_stderr(fun) do
    parent = self()
    stderr = capture_io(:stderr, fn -> send(parent, {:result, fun.()}) end)
    assert_received {:result, result}
    {result, stderr}
  end

  # The interrupt count of the run, which an action sets through the process dictionary.
  defp counter, do: fn -> Process.get(:interrupts, 0) end

  defp kicker(test) do
    fn ->
      send(test, :kicked)
      :ok
    end
  end

  defp recorder(test, result) do
    fn cx ->
      send(test, :acted)
      {:ok, result, cx}
    end
  end

  defp heartbeat(entity),
    do: %Kinds.Waka{entity: entity, type: :file, time: 1.0, plugin: "vf", vf: %{}}

  describe "record" do
    test "PL-1: a state-changing action writes its trace, then its command event, in one batch",
         %{dir: dir} do
      FakeAction.put(needs: :no_repo, mutation: :commit)

      assert run(dir) == 0
      assert_received {:batch, batch}
      refute_received {:batch, _}
      assert kinds(batch) == [:trace, :command]
      assert Enum.map(batch, & &1.seq) == [0, 1]
    end

    test "PL-14: the command event id is the id minted before act, and the reflog message carries it",
         %{dir: dir} do
      test = self()

      FakeAction.put(
        needs: :no_repo,
        act: fn cx ->
          send(test, {:minted, cx.event_id})
          {:ok, :pass, cx}
        end
      )

      assert run(dir) == 0
      assert_received {:minted, id}
      assert command(batch!()).id == id
      assert Reflog.message("commit", id) == "vf: commit #{id}"
    end

    test "PL-19: a read-only action writes no batch, so the spool receives nothing", %{dir: dir} do
      FakeAction.put(name: "status", needs: :repo_optional, mutation: nil)

      assert run(dir) == 0
      refute_received {:batch, _}
    end

    test "PL-11: a policy write records no trace", %{dir: dir} do
      FakeAction.put(name: "policy", needs: :repo_optional, mutation: nil)

      assert run(dir) == 0
      refute_received {:batch, _}
    end

    test "a policy write that changes state records its command event, and no trace", %{dir: dir} do
      FakeAction.put(name: "policy", needs: :no_repo, mutation: :policy)

      assert run(dir) == 0
      assert kinds(batch!()) == [:command]
    end

    test "I3: an action that needs no repository and changes nothing records nothing", %{dir: dir} do
      FakeAction.put(name: "version", needs: :no_repo, mutation: nil)

      assert run(dir, kick: kicker(self())) == 0
      refute_received {:batch, _}
      refute_received :kicked
    end

    test "PL-13: the flush kick runs once, after the batch is written", %{dir: dir} do
      FakeAction.put(needs: :no_repo)

      assert run(dir, kick: kicker(self())) == 0
      assert [{:batch, _batch}, :kicked] = messages()
    end

    test "I4: a record that fails exits 75, names the lost record, and keeps the act's change", %{
      dir: dir
    } do
      test = self()
      FakeAction.put(needs: :no_repo, act: recorder(test, :pass))
      spool = {TestSpool, TestSpool.handle(test, :disk_full)}

      {code, stderr} = with_stderr(fn -> run(dir, spool: spool, kick: kicker(test)) end)

      assert code == 75
      assert_received :acted
      refute_received :kicked
      assert stderr =~ "the work happened, but it was not recorded"
      assert stderr =~ ":disk_full"
    end

    test "a run with no spool cannot record, and exits 75", %{dir: dir} do
      FakeAction.put(needs: :no_repo)

      {code, stderr} = with_stderr(fn -> run(dir, spool: nil) end)

      assert code == 75
      assert stderr =~ ":no_spool"
    end

    test "the act outcome sets the result of the command event and the exit code", %{dir: dir} do
      cases = [
        {:pass, :pass, 0},
        {{:override, "rule"}, :override, 0},
        {{:blocked, "rule"}, :blocked, 1},
        {:stopped, :stopped, 3},
        {:aborted, :aborted, 2},
        {{:error, :gate}, :error, 1}
      ]

      for {outcome, result, code} <- cases do
        FakeAction.put(needs: :no_repo, act: fn cx -> {:ok, outcome, cx} end)

        assert run(dir) == code

        assert {:command, %Kinds.Command{result: ^result, exit_code: ^code}} =
                 command(batch!()).data
      end
    end

    test "the kind events an action emitted are written after the trace and before the command",
         %{dir: dir} do
      FakeAction.put(
        needs: :no_repo,
        act: fn cx ->
          cx =
            cx
            |> Emit.emit(:commit, %{
              result: :pass,
              added: 1,
              deleted: 0,
              files: 1,
              exit_code: 0,
              duration_ms: 2
            })
            |> Emit.emit(:debug, %{"note" => "kept"})
            |> Emit.emit_flow(:start, [%{name: "refs/heads/feature/x", old: nil, new: "abc"}])

          {:ok, :pass, cx}
        end
      )

      assert run(dir) == 0
      batch = batch!()
      assert kinds(batch) == [:trace, :commit, :debug, :flow, :command]
      assert %Kinds.Commit{added: 1} = payload(batch, :commit)
      assert %Kinds.Debug{fields: %{"note" => "kept"}} = payload(batch, :debug)

      flow = payload(batch, :flow)
      assert %Kinds.Flow{op: :start, command: "vf commit", exit_code: 0, result: :pass} = flow
      assert [%Kinds.RefMove{name: "refs/heads/feature/x", new: "abc"}] = flow.refs_changed
    end

    test "a flow event takes the result of the run", %{dir: dir} do
      cases = [{:pass, :pass}, {:stopped, :stopped}, {{:blocked, "rule"}, :error}]

      for {outcome, result} <- cases do
        FakeAction.put(
          needs: :no_repo,
          act: fn cx -> {:ok, outcome, Emit.emit_flow(cx, :finish, [])} end
        )

        run(dir)
        assert %Kinds.Flow{result: ^result} = payload(batch!(), :flow)
      end
    end

    test "without waka.enabled, the builder is not called and no waka event is written", %{
      dir: dir
    } do
      test = self()
      FakeAction.put(needs: :no_repo)

      waka = fn _command, _policy ->
        send(test, :built)
        [heartbeat("a.ex")]
      end

      assert run(dir, waka: waka) == 0
      refute_received :built
      assert kinds(batch!()) == [:trace, :command]
    end

    test "with waka.enabled, each heartbeat is a waka event, before the command event", %{
      dir: dir
    } do
      test = self()
      FakeAction.put(needs: :no_repo)

      waka = fn command, _policy ->
        send(test, {:built, command.kind})
        [heartbeat("a.ex"), heartbeat("b.ex")]
      end

      assert run(dir, policy: policy(%{"waka.enabled" => {:bool, true}}), waka: waka) == 0
      assert_received {:built, :command}
      assert kinds(batch!()) == [:trace, :waka, :waka, :command]
    end

    test "with waka.enabled and no builder, no waka event is written", %{dir: dir} do
      FakeAction.put(needs: :no_repo)

      assert run(dir, policy: policy(%{"waka.enabled" => {:bool, true}})) == 0
      assert kinds(batch!()) == [:trace, :command]
    end

    test "I5: a secret flag's value is redacted in the recorded argv", %{dir: dir} do
      FakeAction.put(needs: :no_repo)

      assert Pipeline.run(FakeAction, ["commit", "-m", "hunter2"], base(dir)) == 0
      assert {:command, %Kinds.Command{command: command}} = command(batch!()).data
      assert command == ["vf", "commit", "-m", "<redacted>"]
    end

    test "PL-8: with send_file_paths = none, no path reaches the recorded command event", %{
      dir: dir
    } do
      FakeAction.put(needs: :no_repo)

      opts =
        Keyword.put(base(dir), :policy, policy(%{"privacy.send_file_paths" => {:str, "none"}}))

      assert Pipeline.run(FakeAction, ["add", "src/secret.ex"], opts) == 0
      command = command(batch!())
      assert {:command, %Kinds.Command{command: ["vf", "add", "<path>"]}} = command.data
      refute Envelope.to_json(command) =~ "src/secret.ex"
    end
  end

  describe "refusals" do
    test "a repository the action needs is refused outside one, and nothing runs", %{dir: dir} do
      FakeAction.put(needs: :repo, act: recorder(self(), :pass))

      {code, stderr} = with_stderr(fn -> run(dir) end)

      assert code == 2
      assert stderr == "vf commit: not in a git repository\n"
      refute_received :acted
      refute_received {:batch, _}
    end

    test "a preflight refusal exits with the code of its tag, and records nothing", %{dir: dir} do
      FakeAction.put(
        needs: :no_repo,
        preflight: fn _cx -> {:error, {:missing_tool, "git is not installed"}} end,
        act: recorder(self(), :pass)
      )

      assert {127, "vf commit: git is not installed\n"} = with_stderr(fn -> run(dir) end)
      refute_received :acted
      refute_received {:batch, _}
    end

    test "any other preflight refusal is a usage error, exit 2", %{dir: dir} do
      FakeAction.put(
        needs: :no_repo,
        preflight: fn _cx -> {:error, {:bad_input, "no message"}} end
      )

      assert {2, "vf commit: no message\n"} = with_stderr(fn -> run(dir) end)
      refute_received {:batch, _}
    end

    test "a missing tool during act exits 127 and is recorded with the error result", %{dir: dir} do
      FakeAction.put(
        needs: :no_repo,
        act: fn _cx -> {:error, {:missing_tool, "just is not installed"}} end
      )

      assert {127, "vf commit: just is not installed\n"} = with_stderr(fn -> run(dir) end)
      assert {:command, %Kinds.Command{result: :error, exit_code: 127}} = command(batch!()).data
    end

    test "any other act error exits 2 and is recorded with the error result", %{dir: dir} do
      FakeAction.put(needs: :no_repo, act: fn _cx -> {:error, {:failed, "the step broke"}} end)

      assert {2, "vf commit: the step broke\n"} = with_stderr(fn -> run(dir) end)
      assert {:command, %Kinds.Command{result: :error, exit_code: 2}} = command(batch!()).data
    end

    test "a reconcile refusal stops the run before act", %{dir: dir} do
      FakeAction.put(needs: :no_repo, act: recorder(self(), :pass))
      reconcile = fn _cx -> {:error, {:precondition, "cursor is locked"}} end

      assert {2, "vf commit: cursor is locked\n"} =
               with_stderr(fn -> run(dir, reconcile: reconcile) end)

      refute_received :acted
      refute_received {:batch, _}
    end
  end

  describe "interrupts" do
    test "PL-3: an interrupt before act exits 130, records nothing, and does not act", %{dir: dir} do
      FakeAction.put(needs: :no_repo, act: recorder(self(), :pass))

      assert run(dir, interrupts: fn -> 1 end) == 130
      refute_received :acted
      refute_received {:batch, _}
    end

    test "PL-4: an interrupt during act records an interrupted command event and exits 130", %{
      dir: dir
    } do
      FakeAction.put(
        needs: :no_repo,
        act: fn cx ->
          Process.put(:interrupts, 1)
          {:ok, :pass, cx}
        end
      )

      assert run(dir, interrupts: counter()) == 130
      batch = batch!()
      assert kinds(batch) == [:trace, :command]

      assert {:command, %Kinds.Command{result: :interrupted, exit_code: 130}} =
               command(batch).data
    end

    test "PL-5: a second interrupt before act exits 130 at once, with nothing recorded", %{
      dir: dir
    } do
      FakeAction.put(needs: :no_repo, act: recorder(self(), :pass))

      assert run(dir, interrupts: fn -> 2 end) == 130
      refute_received :acted
      refute_received {:batch, _}
    end

    test "PL-5: a second interrupt during act exits 130 at once, with nothing recorded", %{
      dir: dir
    } do
      FakeAction.put(
        needs: :no_repo,
        act: fn cx ->
          Process.put(:interrupts, 2)
          {:ok, :pass, cx}
        end
      )

      assert run(dir, interrupts: counter(), kick: kicker(self())) == 130
      refute_received {:batch, _}
      refute_received :kicked
    end
  end

  describe "defaults" do
    test "without options, the policy is loaded and the defaults fill in the rest", %{dir: dir} do
      xdg = Path.join(dir, "xdg")
      File.mkdir_p!(xdg)
      FakeAction.put(needs: :no_repo)
      spool = {TestSpool, TestSpool.handle()}

      assert Pipeline.run(FakeAction, ["commit"],
               cwd: dir,
               env: %{"XDG_CONFIG_HOME" => xdg},
               spool: spool
             ) == 0

      batch = batch!()
      assert Enum.all?(batch, &(&1.machine =~ ~r/\Asha256:[0-9a-f]{16}\z/))
      assert hd(batch).vf_version == to_string(Application.spec(:vf_pipeline, :vsn))
    end
  end
end
