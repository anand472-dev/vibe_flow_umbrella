defmodule Vf.Ledger.NoteTest do
  use ExUnit.Case, async: true

  alias Vf.Ledger.{Attestation, GateResult, Note}
  alias Vf.Schema.Actor

  @commit String.duplicate("a", 40)
  @tree String.duplicate("b", 40)
  @golden Path.expand("../../fixtures/attestation.json", __DIR__)

  defp full do
    %Attestation{
      v: 1,
      commit: @commit,
      tree: @tree,
      patch_id: String.duplicate("c", 40),
      branch_instance: "0191a5a1-0000-7000-8000-000000000001",
      actor: %Actor{kind: :human, human: "user:0123456789abcdef", detected_by: ["git"]},
      gates: %GateResult{
        result: :pass,
        rules_failed: [],
        coverage: 98.5,
        threshold: 98.0,
        tests_passed: true,
        size: %{added: 10, deleted: 2, files: 3, excluded: 1},
        fingerprint: "sha256:0123456789abcdef"
      },
      event_id: "0191a5a1-0000-7000-8000-000000000002",
      vf_version: "0.1.0",
      rebased_from: nil,
      remap_event: nil,
      content_changed: true,
      tests: nil
    }
  end

  # The byte offset of the first top-level `"key":` in the line.
  defp position(line, key) do
    {index, _length} = :binary.match(line, ~s("#{key}":))
    index
  end

  describe "L-1: encode" do
    test "a full attestation encodes to the golden line, with no newline" do
      line = Note.encode(full())
      golden = @golden |> File.read!() |> String.trim_trailing("\n")

      assert line == golden
      refute line =~ "\n"
    end

    test "top-level keys are in sorted order, so the line is stable" do
      line = Note.encode(full())

      positions =
        Enum.map(
          ~w(actor branch_instance commit event_id gates patch_id tree v),
          &position(line, &1)
        )

      assert positions == Enum.sort(positions)
    end

    test "unset optional fields are left out of the line" do
      line = Note.encode(%{full() | patch_id: nil, tests: nil, content_changed: nil})

      refute line =~ ~s("patch_id":)
      refute line =~ ~s("tests":)
      refute line =~ ~s("content_changed":)
    end
  end

  describe "round trip" do
    test "decode(encode(a)) returns a for a full attestation" do
      assert {:ok, [decoded]} = Note.decode(Note.encode(full()))
      assert decoded == full()
    end

    test "a minimal attestation round-trips too" do
      minimal = %Attestation{
        v: 1,
        commit: @commit,
        tree: @tree,
        actor: %Actor{kind: :ci},
        gates: %GateResult{result: :blocked},
        event_id: "e",
        vf_version: "0.1.0"
      }

      assert {:ok, [decoded]} = Note.decode(Note.encode(minimal))
      assert decoded.gates.result == :blocked
      assert decoded.actor.kind == :ci
      assert decoded.patch_id == nil
    end
  end

  describe "decode" do
    test "two lines give two attestations (L-6)" do
      note = Note.encode(full()) <> "\n" <> Note.encode(%{full() | vf_version: "0.2.0"}) <> "\n"

      assert {:ok, [first, second]} = Note.decode(note)
      assert first.vf_version == "0.1.0"
      assert second.vf_version == "0.2.0"
    end

    test "an empty note has no attestations" do
      assert {:ok, []} = Note.decode("")
    end

    test "a line that is not JSON is malformed, and the whole note is refused (I4)" do
      note = Note.encode(full()) <> "\nnot json\n"

      assert {:error, {:malformed, "not json"}} = Note.decode(note)
    end

    test "a line missing a required field is malformed" do
      assert {:error, {:malformed, _line}} = Note.decode(~s({"v":1}))
    end

    test "an unknown actor kind or gate result is malformed" do
      bad_actor = Note.encode(full()) |> String.replace(~s("kind":"human"), ~s("kind":"robot"))
      bad_gate = Note.encode(full()) |> String.replace(~s("result":"pass"), ~s("result":"maybe"))

      assert {:error, {:malformed, _}} = Note.decode(bad_actor)
      assert {:error, {:malformed, _}} = Note.decode(bad_gate)
    end

    test "an actor or gates that is missing or not an object is malformed" do
      object = full() |> Note.encode() |> JSON.decode!()
      without_actor = object |> Map.delete("actor") |> JSON.encode!()
      scalar_gates = object |> Map.put("gates", "pass") |> JSON.encode!()

      assert {:error, {:malformed, _}} = Note.decode(without_actor)
      assert {:error, {:malformed, _}} = Note.decode(scalar_gates)
    end

    test "a line that is valid JSON but not an object is malformed" do
      assert {:error, {:malformed, "[1]"}} = Note.decode("[1]")
    end
  end
end
