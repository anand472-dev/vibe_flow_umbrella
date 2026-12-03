defmodule Vf.Ledger.Note do
  @moduledoc """
  The note codec (C07): one attestation per line, as single-line JSON with sorted keys (I1).

  `encode/1` gives the line for one attestation. `decode/1` reads a whole note and returns every
  attestation in it, or `{:malformed, line}` for the first line that does not parse (I4): a
  note is never read partly. Unset optional fields are left out, so a round trip is exact.
  """

  alias Vf.Ledger.{Attestation, GateResult}
  alias Vf.Schema.Actor

  @verdicts [:pass, :override, :blocked]
  @actor_kinds [:human, :agent, :mixed, :ci, :unknown]

  @doc "The single-line JSON of one attestation, with keys in sorted order."
  @spec encode(Attestation.t()) :: String.t()
  def encode(%Attestation{} = attestation) do
    attestation
    |> to_wire()
    |> Enum.sort()
    |> Map.new()
    |> JSON.encode!()
  end

  @doc """
  The attestations in a note, one per non-empty line. Returns `{:malformed, line}` for the first
  line that is not a valid attestation.
  """
  @spec decode(String.t()) :: {:ok, [Attestation.t()]} | {:error, {:malformed, String.t()}}
  def decode(note) when is_binary(note) do
    note
    |> String.split("\n", trim: true)
    |> Enum.reduce_while({:ok, []}, fn line, {:ok, acc} ->
      case decode_line(line) do
        {:ok, attestation} -> {:cont, {:ok, [attestation | acc]}}
        :error -> {:halt, {:error, {:malformed, line}}}
      end
    end)
    |> case do
      {:ok, attestations} -> {:ok, Enum.reverse(attestations)}
      error -> error
    end
  end

  defp to_wire(%Attestation{} = a) do
    %{
      "v" => a.v,
      "commit" => a.commit,
      "tree" => a.tree,
      "patch_id" => a.patch_id,
      "branch_instance" => a.branch_instance,
      "actor" => actor_wire(a.actor),
      "gates" => gates_wire(a.gates),
      "event_id" => a.event_id,
      "vf_version" => a.vf_version,
      "rebased_from" => a.rebased_from,
      "remap_event" => a.remap_event,
      "content_changed" => a.content_changed,
      "tests" => a.tests
    }
    |> drop_nil()
  end

  defp actor_wire(%Actor{} = actor) do
    %{
      "kind" => Atom.to_string(actor.kind),
      "human" => actor.human,
      "agent" => actor.agent,
      "agent_session" => actor.agent_session,
      "interactive" => actor.interactive,
      "detected_by" => actor.detected_by
    }
    |> drop_nil()
  end

  defp gates_wire(%GateResult{} = gates) do
    %{
      "result" => Atom.to_string(gates.result),
      "rules_failed" => gates.rules_failed,
      "override_msg" => gates.override_msg,
      "coverage" => gates.coverage,
      "threshold" => gates.threshold,
      "tests_passed" => gates.tests_passed,
      "size" => size_wire(gates.size),
      "fingerprint" => gates.fingerprint
    }
    |> drop_nil()
  end

  defp size_wire(nil), do: nil

  defp size_wire(size) do
    Map.new(size, fn {key, value} -> {Atom.to_string(key), value} end)
  end

  defp drop_nil(map), do: map |> Enum.reject(fn {_k, v} -> is_nil(v) end) |> Map.new()

  defp decode_line(line) do
    with {:ok, %{} = object} <- JSON.decode(line),
         {:ok, attestation} <- from_wire(object) do
      {:ok, attestation}
    else
      _ -> :error
    end
  end

  defp from_wire(object) do
    with true <- required?(object),
         {:ok, actor} <- actor_from(Map.get(object, "actor")),
         {:ok, gates} <- gates_from(Map.get(object, "gates")) do
      {:ok,
       %Attestation{
         v: object["v"],
         commit: object["commit"],
         tree: object["tree"],
         patch_id: object["patch_id"],
         branch_instance: object["branch_instance"],
         actor: actor,
         gates: gates,
         event_id: object["event_id"],
         vf_version: object["vf_version"],
         rebased_from: object["rebased_from"],
         remap_event: object["remap_event"],
         content_changed: object["content_changed"],
         tests: object["tests"]
       }}
    else
      _ -> :error
    end
  end

  @required ~w(v commit tree event_id vf_version)

  defp required?(object), do: Enum.all?(@required, &Map.has_key?(object, &1))

  defp actor_from(%{"kind" => kind} = object) do
    case Enum.find(@actor_kinds, &(Atom.to_string(&1) == kind)) do
      nil ->
        :error

      atom ->
        {:ok,
         %Actor{
           kind: atom,
           human: object["human"],
           agent: object["agent"],
           agent_session: object["agent_session"],
           interactive: object["interactive"],
           detected_by: object["detected_by"] || []
         }}
    end
  end

  defp actor_from(_other), do: :error

  defp gates_from(%{"result" => result} = object) do
    case Enum.find(@verdicts, &(Atom.to_string(&1) == result)) do
      nil ->
        :error

      verdict ->
        {:ok,
         %GateResult{
           result: verdict,
           rules_failed: object["rules_failed"] || [],
           override_msg: object["override_msg"],
           coverage: object["coverage"],
           threshold: object["threshold"],
           tests_passed: object["tests_passed"],
           size: size_from(object["size"]),
           fingerprint: object["fingerprint"]
         }}
    end
  end

  defp gates_from(_other), do: :error

  defp size_from(nil), do: nil

  defp size_from(size) do
    %{
      added: size["added"],
      deleted: size["deleted"],
      files: size["files"],
      excluded: size["excluded"]
    }
  end
end
