defmodule Vf.Schema.EnvelopeTest do
  use ExUnit.Case, async: true

  alias Vf.Schema.Actor
  alias Vf.Schema.Envelope
  alias Vf.Schema.Kinds
  alias Vf.Schema.UUID

  @fixtures Path.expand("../../fixtures/envelopes", __DIR__)
  @kinds ~w(command debug flow commit gate test_run reconcile trace waka)
  @required ~w(v id ts recorded_at seq kind machine actor vf_version data)
  @cases 100
  @alnum String.graphemes("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")

  defp read_fixture(name), do: @fixtures |> Path.join(name <> ".json") |> File.read!()

  defp load(name) do
    {:ok, envelope} = Envelope.from_json(read_fixture(name))
    envelope
  end

  defp decoded(envelope), do: envelope |> Envelope.to_json() |> JSON.decode!()

  # Parses the fixture, applies `change` to the JSON object, and reads the result back.
  defp from_changed(name, change) do
    name
    |> read_fixture()
    |> JSON.decode!()
    |> change.()
    |> JSON.encode!()
    |> Envelope.from_json()
  end

  defp null_anywhere?(nil), do: true

  defp null_anywhere?(map) when is_map(map),
    do: map |> Map.values() |> Enum.any?(&null_anywhere?/1)

  defp null_anywhere?(list) when is_list(list), do: Enum.any?(list, &null_anywhere?/1)
  defp null_anywhere?(_scalar), do: false

  describe "S-2: optional fields that are absent" do
    test "the minimal envelope of every kind has no null and no optional key" do
      for kind <- @kinds do
        json = decoded(load(kind <> "-minimal"))

        assert Enum.sort(Map.keys(json)) == Enum.sort(@required), kind
        refute null_anywhere?(json), kind
        assert Enum.sort(Map.keys(json["actor"])) == ["detected_by", "kind"], kind
      end
    end

    test "an unmeasured optional field is omitted, and a measured false is written" do
      envelope = load("command-full")
      json = decoded(envelope)

      assert json["actor"]["interactive"] == false

      unmeasured = %{envelope | actor: %{envelope.actor | interactive: nil}, repo: nil}
      json = decoded(unmeasured)

      refute Map.has_key?(json["actor"], "interactive")
      refute Map.has_key?(json, "repo")
      refute null_anywhere?(json)
    end
  end

  describe "S-3: round trip (I1), property" do
    test "from_json(to_json(e)) == {:ok, e} for arbitrary envelopes" do
      :rand.seed(:exsss, {1, 2, 3})
      bases = Enum.map(@kinds, &load(&1 <> "-full"))

      for _ <- 1..@cases do
        envelope = random_envelope(bases)
        assert Envelope.from_json(Envelope.to_json(envelope)) == {:ok, envelope}
      end
    end
  end

  describe "S-4: unknown fields are ignored" do
    test "an unknown field at every level parses to the same envelope" do
      for kind <- @kinds do
        object = kind |> Kernel.<>("-full") |> read_fixture() |> JSON.decode!()

        extended =
          object
          |> Map.put("future_top", %{"x" => [1, 2]})
          |> put_in(["actor", "future"], "y")
          |> put_in(["repo", "name"], "r")
          |> put_in(["backend", "fallbacks"], ["push"])

        extended =
          if kind == "debug", do: extended, else: put_in(extended, ["data", "future"], true)

        assert {:ok, parsed} = extended |> JSON.encode!() |> Envelope.from_json()
        assert parsed == load(kind <> "-full"), kind
      end
    end
  end

  describe "S-12: kind names" do
    test "the trace kind serialises as trace and the waka kind as waka" do
      assert decoded(load("trace-minimal"))["kind"] == "trace"
      assert decoded(load("waka-minimal"))["kind"] == "waka"
    end

    test "the retired heartbeat name is read as an unknown kind, and written back as it was" do
      assert {:ok, envelope} = from_changed("trace-minimal", &Map.put(&1, "kind", "heartbeat"))
      assert envelope.kind == {:unknown, "heartbeat"}
      assert decoded(envelope)["kind"] == "heartbeat"
    end
  end

  describe "S-13: message_source" do
    test "it is serialised as its string when set, and absent when nil" do
      envelope = load("commit-minimal")
      {:commit, commit} = envelope.data
      set = %{envelope | data: {:commit, %{commit | message_source: "agent:claude"}}}

      assert decoded(set)["data"]["message_source"] == "agent:claude"
      refute Map.has_key?(decoded(envelope)["data"], "message_source")
      assert {:ok, ^set} = set |> Envelope.to_json() |> Envelope.from_json()
    end
  end

  describe "S-14: machine id" do
    test "a machine id is sha256: plus 16 hex digits, and the hostname never appears" do
      machine = Vf.Schema.machine_id("0123456789abcdef", "laptop.local")
      refute machine == Vf.Schema.machine_id("another-salt", "laptop.local")

      envelope = %{load("waka-full") | machine: machine}
      json = Envelope.to_json(envelope)

      assert machine =~ ~r/\Asha256:[0-9a-f]{16}\z/
      assert decoded(envelope)["machine"] == machine
      refute json =~ "laptop.local"
    end
  end

  describe "S-15: failed_apps on a test_run (C08 I6)" do
    test "the names are written when set, omitted when empty, and read back" do
      envelope = load("test_run-minimal")
      {:test_run, run} = envelope.data
      set = %{envelope | data: {:test_run, %{run | failed_apps: ["vf_a", "vf_b"]}}}

      assert decoded(set)["data"]["failed_apps"] == ["vf_a", "vf_b"]
      refute Map.has_key?(decoded(envelope)["data"], "failed_apps")
      assert {:ok, ^set} = set |> Envelope.to_json() |> Envelope.from_json()
    end
  end

  describe "wire shapes and timestamps" do
    test "ts is UTC with exactly three fractional digits" do
      envelope = load("command-minimal")
      assert decoded(envelope)["ts"] == "2026-11-23T10:14:03.512Z"

      zero = %{
        envelope
        | ts: ~U[2026-11-23 10:14:03.000Z],
          recorded_at: ~U[2026-11-23 10:14:03.000Z]
      }

      assert decoded(zero)["ts"] == "2026-11-23T10:14:03.000Z"
    end

    test "a timestamp in another offset is read as the same UTC instant" do
      json =
        read_fixture("command-minimal") |> String.replace("10:14:03.512Z", "11:14:03.512+01:00")

      assert {:ok, parsed} = Envelope.from_json(json)
      assert parsed.ts == ~U[2026-11-23 10:14:03.512Z]
    end

    test "repo and backend are objects, as in the Rust build" do
      json = decoded(load("command-full"))
      assert json["repo"] == %{"id" => "r:0000000000000000"}
      assert json["backend"] == %{"git" => "cli"}
    end

    test "a debug payload is the object as given" do
      assert decoded(load("debug-full"))["data"] == %{
               "n" => 7,
               "note" => "hi",
               "list" => [1, 2],
               "nested" => %{"ok" => true}
             }
    end

    test "the output is one JSON object" do
      assert {:ok, %{}} = load("gate-full") |> Envelope.to_json() |> JSON.decode()
    end
  end

  describe "from_json/1 errors" do
    test "invalid JSON and a non-object are errors" do
      assert {:error, {:invalid_json, _reason}} = Envelope.from_json("{")
      assert {:error, {:invalid, "envelope"}} = Envelope.from_json("[1]")
    end

    test "a missing required field is named" do
      assert {:error, {:missing, "id"}} = from_changed("command-minimal", &Map.delete(&1, "id"))

      assert {:error, {:missing, "data"}} =
               from_changed("command-minimal", &Map.delete(&1, "data"))

      assert {:error, {:missing, "traces"}} =
               from_changed(
                 "trace-minimal",
                 &update_in(&1, ["data"], fn d -> Map.delete(d, "traces") end)
               )
    end

    test "a value of the wrong type is named" do
      assert {:error, {:invalid, "id"}} = from_changed("command-minimal", &Map.put(&1, "id", 1))
      assert {:error, {:invalid, "v"}} = from_changed("command-minimal", &Map.put(&1, "v", "1"))

      assert {:error, {:invalid, "seq"}} =
               from_changed("command-minimal", &Map.put(&1, "seq", "3"))

      assert {:error, {:invalid, "machine"}} =
               from_changed("command-minimal", &Map.put(&1, "machine", 5))

      assert {:error, {:invalid, "data"}} =
               from_changed("command-minimal", &Map.put(&1, "data", 5))

      assert {:error, {:invalid, "data"}} =
               from_changed("debug-minimal", &Map.put(&1, "data", "x"))
    end

    test "a bad timestamp is named" do
      assert {:error, {:invalid, "ts"}} =
               from_changed("command-minimal", &Map.put(&1, "ts", "not a time"))

      assert {:error, {:invalid, "ts"}} = from_changed("command-minimal", &Map.put(&1, "ts", 5))
    end

    test "an unknown kind is read as {:unknown, name}; a non-string kind is named" do
      assert {:ok, %{kind: {:unknown, "nope"}}} =
               from_changed("command-minimal", &Map.put(&1, "kind", "nope"))

      assert {:error, {:invalid, "kind"}} =
               from_changed("command-minimal", &Map.put(&1, "kind", 5))
    end

    test "repo and backend must have their object shapes" do
      assert {:error, {:invalid, "repo"}} =
               from_changed("command-full", &Map.put(&1, "repo", "r:0000000000000000"))

      assert {:error, {:invalid, "repo"}} =
               from_changed("command-full", &Map.put(&1, "repo", %{}))

      assert {:error, {:invalid, "backend"}} =
               from_changed("command-full", &Map.put(&1, "backend", "cli"))

      assert {:error, {:invalid, "backend"}} =
               from_changed("command-full", &Map.put(&1, "backend", %{"git" => "git2"}))

      assert {:ok, %{backend: :wrapper}} =
               from_changed("command-full", &Map.put(&1, "backend", %{"git" => "wrapper"}))

      assert {:error, {:invalid, "backend"}} =
               from_changed("command-full", &Map.put(&1, "backend", %{"git" => 5}))
    end

    test "the actor is checked field by field" do
      assert {:error, {:invalid, "actor"}} =
               from_changed("command-minimal", &Map.put(&1, "actor", "x"))

      assert {:error, {:invalid, "kind"}} =
               from_changed("command-minimal", &put_in(&1, ["actor", "kind"], "bogus"))

      assert {:error, {:invalid, "detected_by"}} =
               from_changed("command-minimal", &put_in(&1, ["actor", "detected_by"], [1]))

      assert {:error, {:invalid, "interactive"}} =
               from_changed("command-full", &put_in(&1, ["actor", "interactive"], "yes"))
    end

    test "a nested struct is checked, and its own missing field is named" do
      assert {:error, {:invalid, "steps"}} =
               from_changed("command-full", &put_in(&1, ["data", "steps"], 5))

      assert {:error, {:invalid, "steps"}} =
               from_changed("command-full", &put_in(&1, ["data", "steps"], [5]))

      assert {:error, {:invalid, "name"}} =
               from_changed(
                 "command-full",
                 &put_in(&1, ["data", "steps", Access.at(0), "name"], 5)
               )

      assert {:error, {:missing, "name"}} =
               from_changed(
                 "command-full",
                 &update_in(&1, ["data", "steps", Access.at(0)], fn s -> Map.delete(s, "name") end)
               )
    end

    test "enum values must be the wire spelling" do
      assert {:error, {:invalid, "result"}} =
               from_changed("command-full", &put_in(&1, ["data", "result"], "nope"))

      assert {:error, {:invalid, "mode"}} =
               from_changed(
                 "command-full",
                 &put_in(&1, ["data", "refs", Access.at(0), "mode"], "sideways")
               )

      assert {:error, {:invalid, "reflog_op"}} =
               from_changed("commit-full", &put_in(&1, ["data", "reflog_op"], "commit_amend"))

      assert {:error, {:invalid, "category"}} =
               from_changed("waka-full", &put_in(&1, ["data", "category"], "running_tests"))
    end

    test "numbers, flags and lists are checked" do
      assert {:error, {:invalid, "escape"}} =
               from_changed("command-full", &put_in(&1, ["data", "escape"], "yes"))

      assert {:error, {:invalid, "coverage"}} =
               from_changed("commit-full", &put_in(&1, ["data", "coverage"], "high"))

      assert {:error, {:invalid, "time"}} =
               from_changed("waka-full", &put_in(&1, ["data", "time"], "now"))

      assert {:error, {:invalid, "measured"}} =
               from_changed(
                 "gate-full",
                 &put_in(&1, ["data", "rules", Access.at(2), "measured"], "x")
               )

      assert {:error, {:invalid, "rules"}} =
               from_changed("gate-full", &put_in(&1, ["data", "rules"], 5))

      assert {:error, {:invalid, "rules"}} =
               from_changed("gate-full", &put_in(&1, ["data", "rules"], [5]))
    end

    test "an optional field written as null reads as absent" do
      assert {:ok, %Envelope{repo: nil}} =
               from_changed("command-minimal", &Map.put(&1, "repo", nil))
    end
  end

  describe "encoding an envelope with a required field unset" do
    test "the nil is written as null, and reading it back reports the field missing" do
      envelope = %{load("command-minimal") | ts: nil}

      assert decoded(envelope)["ts"] == nil
      assert {:error, {:missing, "ts"}} = envelope |> Envelope.to_json() |> Envelope.from_json()
    end
  end

  describe "encoding a mismatched envelope" do
    test "the kind must equal the data tag" do
      envelope = load("command-minimal")

      assert_raise FunctionClauseError, fn ->
        Envelope.to_json(%{envelope | kind: :debug})
      end
    end

    test "the payload must be the struct for its kind" do
      envelope = load("command-minimal")

      assert_raise MatchError, fn ->
        Envelope.to_json(%{envelope | data: {:command, %Kinds.Debug{fields: %{}}}})
      end
    end
  end

  # Seeded draws stand in for StreamData, so the port needs no test dependency.
  defp random_envelope(bases) do
    %{
      Enum.random(bases)
      | id: UUID.v7(),
        ts: ms_datetime(),
        recorded_at: ms_datetime(),
        seq: Enum.random(0..4_294_967_295),
        actor: random_actor(),
        repo: maybe(fn -> "r:" <> text() end),
        branch: maybe(&text/0),
        branch_instance: maybe(&UUID.v7/0),
        worktree: maybe(&text/0),
        vf_version: text(),
        backend: maybe(fn -> Enum.random([:wrapper, :cli]) end)
    }
  end

  defp random_actor do
    %Actor{
      kind: Enum.random([:human, :agent, :mixed, :ci, :unknown]),
      human: maybe(&text/0),
      agent: maybe(&text/0),
      agent_session: maybe(&text/0),
      interactive: maybe(fn -> Enum.random([true, false]) end),
      detected_by: Enum.map(1..Enum.random(0..3)//1, fn _ -> text() end)
    }
  end

  defp ms_datetime do
    datetime = DateTime.from_unix!(Enum.random(0..4_102_444_800_000), :millisecond)
    {microseconds, _precision} = datetime.microsecond
    %{datetime | microsecond: {microseconds, 3}}
  end

  defp maybe(fun), do: if(Enum.random([true, false]), do: fun.(), else: nil)

  defp text, do: Enum.map_join(1..Enum.random(1..12)//1, fn _ -> Enum.random(@alnum) end)
end
