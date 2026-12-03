defmodule Vf.Pipeline.Cx do
  @moduledoc """
  The context of one pipeline run (vf_interface §9.2).

  `event_id` is a UUIDv7, minted once before `act` and never changed (P-I1). `repo`
  and `policy` are opaque terms here, because their types belong to their apps (D-cx).
  `cwd` is the directory the run was started in. It is set for every run, so an action that
  needs no repository, such as `clone`, can resolve its paths.
  `argv` is the arguments the action was run with, the words after `vf` with the command name
  first. It is raw: the pipeline redacts it only in what it records, never in the context.
  `output` is what the action says on standard output, added with `say/2`. The pipeline prints it
  only when the run passes.
  """

  defstruct [:event_id, :repo, :policy, :actor, :env, :cwd, argv: [], output: [], emitted: []]

  @type t :: %__MODULE__{
          event_id: String.t(),
          repo: term() | nil,
          policy: term(),
          actor: map(),
          env: map(),
          cwd: Path.t() | nil,
          argv: [String.t()],
          output: iodata(),
          emitted: [map()]
        }

  @doc "Adds `text` to the output that the run prints on standard output when it passes."
  @spec say(t(), iodata()) :: t()
  def say(%__MODULE__{} = cx, text), do: %{cx | output: [cx.output, text]}
end
