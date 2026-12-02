defmodule Vf.Git.Runner do
  @moduledoc """
  The runner that the vendored git wrapper uses for every git process (ADR-E17). It
  implements the `Git.Runner` behaviour and hands each call to `Vf.Exec`, so the
  wrapper never starts a process by itself.
  """

  @behaviour Git.Runner

  @impl true
  def run(binary, args, opts), do: Vf.Exec.run(binary, args, opts)
end
