defmodule Vf.Commit.Agent.Codex do
  @moduledoc """
  The codex commit-message agent. It is a stub in this build (ADR-E11): every call that can
  fail is refused as not available.
  """

  use Vf.Commit.Stub, name: "codex", binary: "codex", needs_pty: false
end
