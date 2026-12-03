defmodule Vf.Ledger.NotePropertyTest do
  use ExUnit.Case, async: true

  alias Vf.Ledger.{Attestation, GateResult, Note}
  alias Vf.Schema.Actor

  @cases 100
  @hex ~c"0123456789abcdef"
  @kinds [:human, :agent, :mixed, :ci, :unknown]
  @verdicts [:pass, :override, :blocked]
  # Printable ASCII, the characters JSON must escape, and a few multi-byte ones.
  @chars String.graphemes(~s( abcXYZ019!"\\/\t\n{}[]:,éß字😀))

  # The generators are seeded, so a failing case reproduces. Stream data is not a dependency.
  test "L-11: any attestation reads back from its note line" do
    :rand.seed(:exsss, {1, 2, 3})

    for _ <- 1..@cases do
      attestation = attestation()
      assert Note.decode(Note.encode(attestation)) == {:ok, [attestation]}
    end
  end

  defp attestation do
    %Attestation{
      v: 1 + :rand.uniform(1_000),
      commit: hex(40),
      tree: hex(40),
      patch_id: maybe(fn -> hex(40) end),
      branch_instance: maybe(&text/0),
      actor: actor(),
      gates: gates(),
      event_id: text(),
      vf_version: text(),
      rebased_from: maybe(fn -> hex(40) end),
      remap_event: maybe(&text/0),
      content_changed: maybe(&boolean/0),
      tests: maybe(&text/0)
    }
  end

  defp actor do
    %Actor{
      kind: Enum.random(@kinds),
      human: maybe(&text/0),
      agent: maybe(&text/0),
      agent_session: maybe(&text/0),
      interactive: maybe(&boolean/0),
      detected_by: texts(3)
    }
  end

  defp gates do
    %GateResult{
      result: Enum.random(@verdicts),
      rules_failed: texts(3),
      override_msg: maybe(&text/0),
      coverage: maybe(&float/0),
      threshold: maybe(&float/0),
      tests_passed: maybe(&boolean/0),
      size: maybe(&size/0),
      fingerprint: maybe(&text/0)
    }
  end

  defp size do
    %{
      added: :rand.uniform(1_000) - 1,
      deleted: :rand.uniform(1_000) - 1,
      files: :rand.uniform(100) - 1,
      excluded: :rand.uniform(100) - 1
    }
  end

  # Returns nil, or what `gen` makes, with equal chance.
  defp maybe(gen), do: if(boolean(), do: gen.(), else: nil)

  defp boolean, do: :rand.uniform(2) == 1

  defp float, do: :rand.uniform() * 1_000

  # Between none and `max` texts.
  defp texts(max), do: for(_ <- 1..max//1, boolean(), do: text())

  defp text do
    length = :rand.uniform(12) - 1
    for _ <- 1..length//1, into: "", do: Enum.random(@chars)
  end

  defp hex(length) do
    for _ <- 1..length//1, into: "", do: <<Enum.random(@hex)>>
  end
end
