defmodule Vf.CLI.Commands do
  @moduledoc """
  The names of the `vf` subcommands, in the order `vf help` lists them. The completion script
  reads them here, because a pipeline action cannot read the command table of the entry app
  (`Vf.Main`), which depends on this app. A test in `vf` holds the two lists equal.
  """

  @names ~w(add clone commit completion debug delete doctor finish flush git help init integrate
            log overview policy promote publish push rebase release rename shell-init start
            status sync tag test unstage update version worktree)

  @doc "Returns every subcommand name, sorted."
  @spec names() :: [String.t()]
  def names, do: @names
end
