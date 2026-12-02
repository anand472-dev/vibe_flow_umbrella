defmodule Vf.Commit.Agent.Claude do
  @moduledoc """
  The claude commit-message agent. It is a stub in this build (ADR-E11): every call that can
  fail is refused as not available.
  """

  use Vf.Commit.Stub, name: "claude", binary: "claude", needs_pty: false
end
