defmodule Vf.Git.Error do
  @moduledoc """
  The error of a `Vf.Git.Backend` callback from the planned surface (C15). Each shape says
  what went wrong:

    * `{:spawn, message}`: git could not be started, or a file that the call needs could
      not be prepared (for example, the scratch index of `worktree_tree/2`).
    * `{:failed, code, output}`: git ran and exited with a non-zero code. `output` is what
      git printed.
    * `:interrupted`: the call was stopped before git finished (its timeout passed).
    * `{:parse, output}`: git printed output that the implementation could not read.
  """

  @type t ::
          {:spawn, String.t()}
          | {:failed, code :: non_neg_integer(), output :: String.t()}
          | :interrupted
          | {:parse, String.t()}
end
