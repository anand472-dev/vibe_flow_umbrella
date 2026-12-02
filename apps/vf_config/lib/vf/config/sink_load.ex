defmodule Vf.Config.SinkLoad do
  @moduledoc """
  The sinks declared in the user file. Each sink has a `key` of the form
  `<namespace>.<name>`, its `kind`, and the `raw` declaration as written.
  """

  @type sink :: %{key: String.t(), kind: String.t(), raw: map()}
  @type t :: %__MODULE__{sinks: [sink()], warnings: [String.t()]}

  defstruct sinks: [], warnings: []
end
