defmodule Vf.CLI.Git do
  @moduledoc """
  `vf git ARG...` as a pipeline action (`Vf.Pipeline.Action`). It runs git with the arguments as
  given, through the repository's backend (`run/2`), and prints git's standard output when the run
  passes. Git's standard error is printed as it comes.

  The backend is always `wrapper` (C03, C14, D9), whatever `git.backend` says, because
  `Vf.Config.git_backend/2` selects it for this command. A git call that exits non-zero is a failure of
  the run, with exit 2 and git's output in the message. The pipeline's exit codes are the table of C14,
  so git's own status is not passed on.

  `vf git push` is refused as `vf push` is (ADR-E11). The refusal comes before the spool opens, so the
  entry app asks `refusal/1` before it runs the pipeline, and no spool or git call happens.

  The arguments can change the repository, so the mutation is `:git`, and the run records a trace and a
  `command` event. The command event holds the arguments after redaction (`Vf.Pipeline.Sanitise`).
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Pipeline.Cx

  @usage "usage: git ARG..."

  @refusal "vf git: not available yet\n"

  # The global options of git that take their value as the next word, such as `-C dir` or `-c name=value`.
  # git reads that word as the value, so it is not the subcommand. Every other option before the subcommand
  # stands alone, or takes its value attached with `=`. `--exec-path` takes no separate value, as git reads it.
  @value_options ~w(-C -c --git-dir --work-tree --namespace --config-env)

  @doc """
  Returns the refusal of `vf git push`, or nil when git's subcommand is not `push`. The refusal is the one
  `vf push` gets: "not available yet", exit 2 (ADR-E11). The subcommand is the first word that is not a
  global option, as git reads them, so `git -C dir push` and `git --no-pager push` are refused, and a
  `push` that is an argument of another subcommand is not.
  """
  @spec refusal([String.t()]) :: String.t() | nil
  def refusal(["git" | args]) do
    if subcommand(args) == "push", do: @refusal, else: nil
  end

  def refusal(_argv), do: nil

  defp subcommand([option | rest]) when option in @value_options,
    do: subcommand(Enum.drop(rest, 1))

  defp subcommand(["-" <> _option | rest]), do: subcommand(rest)
  defp subcommand([word | _rest]), do: word
  defp subcommand([]), do: nil

  @impl true
  def name, do: "git"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :git

  @impl true
  def preflight(%Cx{argv: ["git" | [_ | _]]} = cx), do: {:ok, cx}
  def preflight(_cx), do: {:error, {:usage, @usage}}

  @impl true
  def act(%Cx{argv: ["git" | args], repo: repo} = cx) do
    case repo.backend.run(repo.handle, args) do
      {:ok, %{status: 0, stdout: stdout, stderr: stderr}} ->
        IO.write(:stderr, stderr)
        {:ok, :pass, Cx.say(cx, stdout)}

      {:ok, %{status: status, stdout: stdout, stderr: stderr}} ->
        {:error, {:failed, "git exited with #{status}: " <> String.trim(stderr <> stdout)}}

      {:error, reason} ->
        {:error, {:failed, "git could not run: " <> inspect(reason)}}
    end
  end
end
