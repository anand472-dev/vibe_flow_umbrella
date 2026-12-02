defmodule Vf.Commit.Agent.Agy do
  @moduledoc """
  The agy commit-message agent. It is a stub in this build (ADR-E11): every call that can
  fail is refused as not available.
  """

  use Vf.Commit.Stub, name: "agy", binary: "agy", needs_pty: true
end
