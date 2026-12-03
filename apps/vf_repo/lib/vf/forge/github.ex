defmodule Vf.Forge.GitHub do
  @moduledoc """
  The GitHub forge adapter. It is a stub in this build (ADR-E11), so every call is refused
  as not available, and vf_repo never reaches the forge through it.
  """

  use Vf.Forge.Stub, flavour: :github, cli: {"gh", "2.93.0"}
end
