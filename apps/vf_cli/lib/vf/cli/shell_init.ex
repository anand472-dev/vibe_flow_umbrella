defmodule Vf.CLI.ShellInit do
  @moduledoc """
  `vf shell-init <shell>`: prints a shell function that runs `vf` and moves the shell into the
  worktree that the command reports. The handover for it is in the sibling project
  (`docs/handover/vf_shell_init.md`); the reference it ports is not on disk, so the function
  body is this app's own.

  The function gives `vf` a file through the `VF_CD` variable. A command that moves into a
  worktree writes that worktree's path into the file. After the command, the function changes into
  the path if the file holds one, and it returns the command's exit code. The command never asks
  git for anything. Shells: bash, zsh and fish.
  """

  @shells ~w(bash zsh fish)

  @help """
  usage: vf shell-init <bash|zsh|fish>
    prints a shell function that runs vf, and moves the shell into the worktree a command reports
    bash|zsh|fish  the shell to write the function for
  """

  @posix ~S"""
  vf() {
    local vf_cd_file vf_status
    vf_cd_file="$(mktemp)" || return 1
    VF_CD="$vf_cd_file" command vf "$@"
    vf_status=$?
    if [ -s "$vf_cd_file" ]; then
      cd -- "$(cat "$vf_cd_file")" || vf_status=1
    fi
    rm -f -- "$vf_cd_file"
    return "$vf_status"
  }
  """

  @fish ~S"""
  function vf
      set -l vf_cd_file (mktemp)
      env VF_CD=$vf_cd_file command vf $argv
      set -l vf_status $status
      if test -s $vf_cd_file
          if not cd (cat $vf_cd_file)
              set vf_status 1
          end
      end
      rm -f $vf_cd_file
      return $vf_status
  end
  """

  @doc "Runs `vf shell-init` with its arguments. Returns the exit code, stdout and stderr."
  @spec run([String.t()]) :: {0 | 2, String.t(), String.t()}
  def run(["-h"]), do: {0, @help, ""}
  def run(["--help"]), do: {0, @help, ""}
  def run([shell]) when shell in @shells, do: {0, script(shell), ""}
  def run([]), do: {2, "", "vf shell-init: a shell is required\n" <> @help}

  def run([shell]),
    do: {2, "", "vf shell-init: unknown shell #{shell}; use bash, zsh or fish\n"}

  def run(_args), do: {2, "", "vf shell-init: one shell is expected\n" <> @help}

  defp script("fish"), do: @fish
  defp script(_posix), do: @posix
end
