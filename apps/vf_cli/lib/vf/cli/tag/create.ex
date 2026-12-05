defmodule Vf.CLI.Tag.Create do
  @moduledoc """
  `vf tag` with no argument, as a pipeline action (`Vf.Pipeline.Action`). It runs the four checks of
  `vf tag --check` first (`Vf.CLI.Tag.checks/2`). When one fails, its `FAIL` lines are printed, no tag
  is created, and the run exits 1.

  When every check passes, each app gets the annotated tag `<app>-v<version>` on HEAD, with the message
  `<app> <version>`, in name order. A tag that exists is kept. The run prints one line for each app,
  `created <tag>` or `exists <tag>`. It never pushes: there is no remote call.

  Its mutation is `:tag`, so a run records a trace and a `command` event. `vf tag --check` is read-only.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.CLI.Tag
  alias Vf.Pipeline.Cx

  @usage "usage: tag [--check]"

  @impl true
  def name, do: "tag"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :tag

  @impl true
  def preflight(%Cx{argv: ["tag"]} = cx), do: {:ok, cx}
  def preflight(_cx), do: {:error, {:usage, @usage}}

  @impl true
  def act(%Cx{repo: repo} = cx) do
    case Tag.members(repo.root) do
      [] ->
        {:error, {:usage, "not a Mix umbrella"}}

      members ->
        checks = Tag.checks(repo, members)

        case Tag.outcome(checks) do
          :pass -> create(cx, repo, members)
          blocked -> {:ok, blocked, Enum.reduce(Tag.failures(checks), cx, &Cx.say(&2, &1))}
        end
    end
  end

  # A tag that git refuses stops the run. The lines of the tags made before it are not printed, and a
  # rerun reports them as exists. shortcut: an error drops the output, upgrade when a run must print it.
  defp create(cx, repo, members) do
    Enum.reduce_while(members, {:ok, :pass, cx}, fn member, {:ok, :pass, cx} ->
      case tag(repo, member) do
        {:ok, line} -> {:cont, {:ok, :pass, Cx.say(cx, line)}}
        {:error, message} -> {:halt, {:error, {:failed, message}}}
      end
    end)
  end

  # A tag that exists is kept. A read that fails counts as no tag, and git then refuses to create a
  # tag that exists, so no tag moves.
  defp tag(%{handle: handle, backend: backend}, %{app: app, version: version}) do
    name = "#{app}-v#{version}"

    case backend.ref_tip(handle, "refs/tags/" <> name) do
      {:ok, _commit} -> {:ok, "exists #{name}\n"}
      {:error, _reason} -> create_tag(backend, handle, name, "#{app} #{version}")
    end
  end

  defp create_tag(backend, handle, name, message) do
    case backend.tag_create(handle, name, message) do
      :ok -> {:ok, "created #{name}\n"}
      {:error, reason} -> {:error, "git could not create the tag #{name}: #{describe(reason)}"}
    end
  end

  defp describe({:failed, code, output}), do: "exit #{code}: #{String.trim(output)}"
  defp describe(reason), do: inspect(reason)
end
