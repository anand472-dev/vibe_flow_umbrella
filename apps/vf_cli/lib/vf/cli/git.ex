defmodule Vf.CLI.Git do
  @moduledoc """
  `vf git ARG...` as a pipeline action (`Vf.Pipeline.Action`). It runs git with the arguments as
  given, through the repository's backend (`run/2`), and prints git's standard output when the run
  passes. Git's standard error is printed as it comes.

  The backend is always `cli` (C03, C14, D9), whatever `git.backend` says, because `Vf.Config.git_backend/2`
  selects it for this command. In this build the `cli` backend refuses every call, so `vf git` exits 2
  with the backend's message, and nothing runs. A git call that exits non-zero is a failure of the run,
  with exit 2 and git's output in the message. The pipeline's exit codes are the table of C14, so git's
  own status is not passed on.

  The arguments can change the repository, so the mutation is `:git`, and the run records a trace and a
  `command` event. The command event holds the arguments after redaction (`Vf.Pipeline.Sanitise`).
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Pipeline.Cx

  @usage "usage: git ARG..."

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

      {:error, {:not_available, _message} = error} ->
        {:error, error}

      {:error, reason} ->
        {:error, {:failed, "git could not run: " <> inspect(reason)}}
    end
  end
end
