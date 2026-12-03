defmodule Vf.Forge.GitLab do
  @moduledoc """
  The GitLab forge adapter. It is a stub in this build (ADR-E11), so every call is refused
  as not available, and vf_repo never reaches the forge through it.
  """

  use Vf.Forge.Stub, flavour: :gitlab, cli: {"glab", "1.0.0"}
end
