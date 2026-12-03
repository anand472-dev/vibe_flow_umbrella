defmodule Vf.SpoolTest do
  use ExUnit.Case, async: true

  alias Vf.Schema.Envelope
  alias Vf.Spool
  alias Vf.Spool.{ActorInput, Frame, PathEnv}

  @fixture Path.expand("../../fixtures/envelope.json", __DIR__)
  @cases 200

  # Each test works in its own directory under the system temporary directory, never in the
  # repository, the home directory or a state directory. The directory is removed when the test
  # ends, including any directory a test made read-only.
  setup do
    dir = Path.join(System.tmp_dir!(), "vf_spool-" <> random_name())
    File.mkdir_p!(dir)
    on_exit(fn -> remove_tree(dir) end)

    %{tmp_dir: dir}
  end

  defp random_name, do: :crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)

  defp remove_tree(dir) do
    [dir | Path.wildcard(Path.join(dir, "**"), match_dot: true)]
    |> Enum.filter(&File.dir?/1)
    |> Enum.each(&File.chmod(&1, 0o700))

    File.rm_rf!(dir)
  end

  defp env(dir), do: %PathEnv{vf_state_dir: dir}

  defp spool_dir(dir), do: Path.join(dir, "spool")

  # The counter of a decoded debug envelope.
  defp n_of(%Envelope{data: {:debug, %{fields: fields}}}), do: fields["n"]

  defp lock_path(dir), do: Path.join(spool_dir(dir), "writer.lock")

  defp envelope(n) do
    {:ok, envelope} =
      @fixture
      |> File.read!()
      |> JSON.decode!()
      |> put_in(["data", "n"], n)
      |> JSON.encode!()
      |> Envelope.from_json()

    envelope
  end

  describe "open_spool" do
    test "A-8 creates the directory and holds the writer lock", %{tmp_dir: dir} do
      assert {:ok, spool} = Spool.open_spool(env(dir))

      assert spool.dir == spool_dir(dir)
      assert spool.lock == lock_path(dir)
      assert File.exists?(lock_path(dir))
      assert spool.schema_version == length(Vf.Schema.Spool.migrations())
      assert File.dir?(Path.join(spool_dir(dir), "segments"))
    end

    test "a second writer on the same spool is refused as locked, and the lock is kept", %{
      tmp_dir: dir
    } do
      {:ok, first} = Spool.open_spool(env(dir))

      assert {:error, {:locked, lock}} = Spool.open_spool(env(dir))
      assert lock == lock_path(dir)
      assert File.exists?(lock_path(dir))

      Spool.close(first)
    end

    test "closing releases the lock, so the next writer can open", %{tmp_dir: dir} do
      {:ok, first} = Spool.open_spool(env(dir))
      :ok = Spool.close(first)

      refute File.exists?(lock_path(dir))
      assert {:ok, _second} = Spool.open_spool(env(dir))
    end

    test "A-8 a spool directory that cannot be created is unwritable, with its path", %{
      tmp_dir: dir
    } do
      state = Path.join(dir, "state")
      File.mkdir_p!(state)
      File.chmod!(state, 0o500)

      assert {:error, {:unwritable, path, _reason}} = Spool.open_spool(env(state))
      assert path == Path.join(state, "spool")
    end

    test "a spool directory that is not writable refuses the lock as unwritable", %{tmp_dir: dir} do
      File.mkdir_p!(spool_dir(dir))
      File.chmod!(spool_dir(dir), 0o500)

      assert {:error, {:unwritable, path, _reason}} = Spool.open_spool(env(dir))
      assert path == spool_dir(dir)
      refute File.exists?(lock_path(dir))
    end

    test "A-9 a schema newer than this build is refused, and nothing is written", %{tmp_dir: dir} do
      File.mkdir_p!(spool_dir(dir))
      File.write!(Path.join(spool_dir(dir), "schema"), "99\n")
      supported = length(Vf.Schema.Spool.migrations())

      assert {:error, {:newer, 99, ^supported}} = Spool.open_spool(env(dir))
      assert File.read!(Path.join(spool_dir(dir), "schema")) == "99\n"
      refute File.exists?(lock_path(dir))
    end

    test "a corrupt schema file is unwritable, with a reason", %{tmp_dir: dir} do
      File.mkdir_p!(spool_dir(dir))
      File.write!(Path.join(spool_dir(dir), "schema"), "not a version")

      assert {:error, {:unwritable, path, "the schema file is corrupt"}} =
               Spool.open_spool(env(dir))

      assert path == spool_dir(dir)
      refute File.exists?(lock_path(dir))
    end

    test "a schema file that cannot be read is unwritable, with the reason", %{tmp_dir: dir} do
      File.mkdir_p!(Path.join(spool_dir(dir), "schema"))

      assert {:error, {:unwritable, _path, ":eisdir"}} = Spool.open_spool(env(dir))
    end
  end

  describe "open_spool_read_only" do
    test "A-10 a missing spool is nil, and nothing is created", %{tmp_dir: dir} do
      assert {:ok, nil} = Spool.open_spool_read_only(env(dir))
      refute File.exists?(spool_dir(dir))
    end

    test "an existing spool opens without a lock, and reads work", %{tmp_dir: dir} do
      {:ok, writer} = Spool.open_spool(env(dir))
      :ok = Spool.write_batch(writer, [envelope(4)])
      :ok = Spool.close(writer)

      assert {:ok, reader} = Spool.open_spool_read_only(env(dir))
      assert reader.lock == nil
      assert {:ok, [event]} = Spool.read_events(reader)
      assert n_of(event) == 4
    end

    test "a read-only handle refuses to write with its path, and closing it does nothing", %{
      tmp_dir: dir
    } do
      {:ok, writer} = Spool.open_spool(env(dir))
      :ok = Spool.close(writer)
      {:ok, reader} = Spool.open_spool_read_only(env(dir))

      assert {:error, {:read_only, path}} = Spool.write_batch(reader, [envelope(1)])
      assert path == spool_dir(dir)
      refute File.exists?(Path.join([spool_dir(dir), "segments", "events.ndjson"]))
      assert :ok = Spool.close(reader)
    end

    test "a newer schema is refused on read too", %{tmp_dir: dir} do
      File.mkdir_p!(spool_dir(dir))
      File.write!(Path.join(spool_dir(dir), "schema"), "99")
      supported = length(Vf.Schema.Spool.migrations())

      assert {:error, {:newer, 99, ^supported}} = Spool.open_spool_read_only(env(dir))
    end

    test "a corrupt schema is unwritable on read too", %{tmp_dir: dir} do
      File.mkdir_p!(spool_dir(dir))
      File.write!(Path.join(spool_dir(dir), "schema"), "x")

      assert {:error, {:unwritable, _path, "the schema file is corrupt"}} =
               Spool.open_spool_read_only(env(dir))
    end

    test "a schema file that cannot be read is unwritable on read too", %{tmp_dir: dir} do
      File.mkdir_p!(Path.join(spool_dir(dir), "schema"))

      assert {:error, {:unwritable, _path, ":eisdir"}} = Spool.open_spool_read_only(env(dir))
    end
  end

  describe "frames" do
    test "A-11 a frame write ends with exactly one sync, and the lock is still held", %{
      tmp_dir: dir
    } do
      test_pid = self()
      segment = Path.join([spool_dir(dir), "segments", "events.ndjson"])

      # The seam reports each sync with the segment bytes as they are on disk at that moment.
      sync = fn io ->
        send(test_pid, {:synced, File.read!(segment)})
        :file.sync(io)
      end

      {:ok, spool} = Spool.open_spool(env(dir), sync: sync)
      events = [envelope(1), envelope(2)]

      assert :ok = Spool.write_batch(spool, events)
      assert_received {:synced, bytes}
      refute_received {:synced, _}
      assert bytes == Frame.encode(events)

      assert :ok = Spool.write_batch(spool, [envelope(3)])
      assert_received {:synced, _}
      refute_received {:synced, _}

      assert {:ok, [_, _, _] = read} = Spool.read_events(spool)
      assert Enum.map(read, &n_of/1) == [1, 2, 3]
      assert File.exists?(lock_path(dir))

      Spool.close(spool)
    end

    test "a batch of no events writes nothing", %{tmp_dir: dir} do
      {:ok, spool} = Spool.open_spool(env(dir))

      assert :ok = Spool.write_batch(spool, [])
      refute File.exists?(Path.join([spool_dir(dir), "segments", "events.ndjson"]))

      Spool.close(spool)
    end

    test "a spool with no segment has no events", %{tmp_dir: dir} do
      {:ok, spool} = Spool.open_spool(env(dir))

      assert {:ok, []} = Spool.read_events(spool)

      Spool.close(spool)
    end

    test "a segment that cannot be written is an I/O error", %{tmp_dir: dir} do
      {:ok, spool} = Spool.open_spool(env(dir))
      segments = Path.join(spool_dir(dir), "segments")
      File.chmod!(segments, 0o500)

      assert {:error, {:io, :eacces}} = Spool.write_batch(spool, [envelope(1)])

      Spool.close(spool)
    end

    test "a failed sync is an I/O error", %{tmp_dir: dir} do
      {:ok, spool} = Spool.open_spool(env(dir), sync: fn _io -> {:error, :enospc} end)

      assert {:error, {:io, :enospc}} = Spool.write_batch(spool, [envelope(1)])

      Spool.close(spool)
    end

    test "a segment that cannot be read is an I/O error", %{tmp_dir: dir} do
      {:ok, spool} = Spool.open_spool(env(dir))
      File.mkdir_p!(Path.join([spool_dir(dir), "segments", "events.ndjson"]))

      assert {:error, {:io, :eisdir}} = Spool.read_events(spool)

      Spool.close(spool)
    end

    test "the events of several batches read back in order", %{tmp_dir: dir} do
      {:ok, spool} = Spool.open_spool(env(dir))
      :ok = Spool.write_batch(spool, [envelope(1)])
      :ok = Spool.write_batch(spool, [envelope(2), envelope(3)])

      assert {:ok, events} = Spool.read_events(spool)
      assert Enum.map(events, &n_of/1) == [1, 2, 3]

      Spool.close(spool)
    end
  end

  describe "detect" do
    test "A-1 an explicit human flag is human, recorded as the flag" do
      actor = Spool.detect(%ActorInput{flag: "human"})

      assert actor.kind == :human
      assert actor.detected_by == ["flag"]
      assert actor.interactive == false
    end

    test "A-2 a coding agent's marker is not an actor: the kind is unknown and nothing is recorded" do
      actor = Spool.detect(%ActorInput{env: %{"CLAUDECODE" => "1"}, stdin_is_tty: false})

      assert actor.kind == :unknown
      assert actor.detected_by == []
    end

    test "A-3 CI set to true is a CI job" do
      actor = Spool.detect(%ActorInput{env: %{"CI" => "true"}})

      assert actor.kind == :ci
      assert actor.detected_by == ["env:CI"]
    end

    test "CI set to 1 is a CI job, and any other CI value is not" do
      assert Spool.detect(%ActorInput{env: %{"CI" => "1"}}).kind == :ci
      assert Spool.detect(%ActorInput{env: %{"CI" => "no"}}).kind == :unknown
    end

    test "A-4 a terminal with no markers is an interactive human" do
      actor = Spool.detect(%ActorInput{stdin_is_tty: true})

      assert actor.kind == :human
      assert actor.interactive == true
      assert actor.detected_by == ["tty"]
    end

    test "A-5 nothing at all is unknown" do
      actor = Spool.detect(%ActorInput{})

      assert actor.kind == :unknown
      assert actor.detected_by == []
      assert actor.interactive == false
    end

    test "A-6 an agent name in the flag is not handled here: unknown, with the flag recorded" do
      actor = Spool.detect(%ActorInput{flag: "agent:codex"})

      assert actor.kind == :unknown
      assert actor.detected_by == ["flag"]
    end

    test "VF_ACTOR is read when no flag is given, and a flag overrides it" do
      assert Spool.detect(%ActorInput{env: %{"VF_ACTOR" => "ci"}}).kind == :ci
      assert Spool.detect(%ActorInput{flag: "human", env: %{"VF_ACTOR" => "ci"}}).kind == :human

      assert Spool.detect(%ActorInput{env: %{"VF_ACTOR" => "agent:x"}}).detected_by == [
               "env:VF_ACTOR"
             ]
    end

    test "a step that matched without a kind is recorded before the next step wins" do
      actor = Spool.detect(%ActorInput{flag: "agent:x", env: %{"CI" => "true"}})

      assert actor.kind == :ci
      assert actor.detected_by == ["flag", "env:CI"]
    end

    test "A-7 the marker table is the two entries CI and VF_ACTOR" do
      assert Spool.markers() == ["CI", "VF_ACTOR"]
    end

    test "A-12 detect is deterministic, never returns agent, and reports the terminal as measured" do
      :rand.seed(:exsss, {1, 2, 3})

      for _ <- 1..@cases do
        input = random_input()
        actor = Spool.detect(input)

        assert actor == Spool.detect(input)
        assert actor.kind != :agent
        assert actor.interactive == input.stdin_is_tty
      end
    end
  end

  # Seeded draws stand in for StreamData, so the port needs no test dependency.
  defp random_input do
    %ActorInput{
      flag: Enum.random([nil, "human", "ci", "agent:x", ""]),
      env: random_env(),
      stdin_is_tty: Enum.random([true, false])
    }
  end

  defp random_env do
    [{"CI", ["true", "1", "no"]}, {"VF_ACTOR", ["human", "ci", "zzz"]}]
    |> Enum.flat_map(fn {name, values} ->
      if Enum.random([true, false]), do: [{name, Enum.random(values)}], else: []
    end)
    |> Map.new()
  end
end
