defmodule Vf.CLI.Completion.Scripts do
  @moduledoc """
  The templates of the completion scripts that `vf completion` prints. Each function takes the
  subcommand names and returns the text of a script that completes them after `vf`, and nothing
  else. The bash and fish scripts are sourced. The zsh script is sourced after `compinit`, and it
  does nothing when `compdef` is not defined.
  """

  @doc "The bash script. It completes the names in the first argument of `vf`."
  @spec bash([String.t()]) :: String.t()
  def bash(names) do
    """
    _vf_complete() {
      local cur="${COMP_WORDS[COMP_CWORD]}"
      if [ "$COMP_CWORD" -eq 1 ]; then
        COMPREPLY=($(compgen -W "#{Enum.join(names, " ")}" -- "$cur"))
      fi
    }
    complete -F _vf_complete vf
    """
  end

  @doc "The zsh script. It completes the names in the first argument of `vf`."
  @spec zsh([String.t()]) :: String.t()
  def zsh(names) do
    """
    #compdef vf
    _vf() {
      if (( CURRENT == 2 )); then
        compadd -- #{Enum.join(names, " ")}
      fi
    }
    if (( $+functions[compdef] )); then
      compdef _vf vf
    fi
    """
  end

  @doc "The fish script. It completes the names where no subcommand is typed yet."
  @spec fish([String.t()]) :: String.t()
  def fish(names) do
    """
    complete -c vf -f -n __fish_use_subcommand -a '#{Enum.join(names, " ")}'
    """
  end
end
