defmodule Vf.Forge.Gitea do
  @moduledoc """
  The Gitea forge adapter. It is a stub in this build (ADR-E11), so every call is refused
  as not available, and vf_repo never reaches the forge through it.
  """

  use Vf.Forge.Stub, flavour: :gitea, cli: {"tea", "0.16.0"}
end
