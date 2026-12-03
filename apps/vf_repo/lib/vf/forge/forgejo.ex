defmodule Vf.Forge.Forgejo do
  @moduledoc """
  The Forgejo forge adapter. It is a stub in this build (ADR-E11), so every call is refused
  as not available, and vf_repo never reaches the forge through it.
  """

  use Vf.Forge.Stub, flavour: :forgejo, cli: {"tea", "0.16.0"}
end
