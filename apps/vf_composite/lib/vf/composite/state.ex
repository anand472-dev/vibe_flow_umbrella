defmodule Vf.Composite.State do
  @moduledoc """
  The persisted state of a composite run that is in progress (C12, the state that a stopped run keeps).

  One file per repository, `vf-composite.json`, in the common git directory, so every worktree of the
  repository sees the same run. It is not in the user's config and not in the spool. The file exists
  only while a run is in progress: a run that finishes or is aborted removes it. A file that does not
  decode is corrupt, and `read/1` returns a refusal for it, never a crash.

  The fields are:

    * `id`: the event id of the run's first invocation.
    * `command`: `rebase`, `update` or `sync`.
    * `path`: the worktree the rebase runs in. A continue or an abort goes there, wherever it is run from.
    * `branch`: the branch the run rebases, or `nil` when it rebases none.
    * `steps`: the plan, as tuples (see `t:step/0`). `next` counts the steps that are done (I1).
    * `status`: `:running`, or `{:stopped, at, continue_with}` when a conflict, a failed remap or a failing
      retest stopped it.
    * `rebase`: `%{branch, head, upstream}` of the rebase, or `nil`. `head` is the commit the branch had
      before the rebase, which an abort puts back.
    * `moved`: the branch moves that the run made before its rebase, each as `%{ref, before, after}`.
      An abort moves them back.
    * `tip`: the branch's commit when a retest stopped the run, which an abort checks before it puts the
      branch back. `nil` otherwise.
    * `resumes`: how many times the run was continued.
  """

  alias Vf.Flow.FlowError
  alias Vf.Flow.Store
  alias Vf.Pipeline.Repo

  @state_file "vf-composite.json"
  @version 1
  @stop_points %{
    "fetch" => :fetch,
    "fast_forward" => :fast_forward,
    "rebase" => :rebase,
    "retest" => :retest,
    "remap" => :remap
  }

  @typedoc "One step of a plan: fetch origin, fast-forward a checked-out branch to its remote branch, fast-forward a branch to a source ref, rebase the run's branch, retest it, or remap the attestations."
  @type step ::
          {:fetch}
          | {:merge_ff, String.t(), String.t()}
          | {:fast_forward, String.t(), String.t()}
          | {:rebase, String.t()}
          | {:retest}
          | {:remap}

  @typedoc "A branch move: the ref, the value it had and the value it got."
  @type move :: %{ref: String.t(), before: String.t(), after: String.t()}

  @type status :: :running | {:stopped, atom(), String.t()}

  @type t :: %__MODULE__{
          id: String.t(),
          command: String.t(),
          path: Path.t(),
          branch: String.t() | nil,
          steps: [step()],
          next: non_neg_integer(),
          status: status(),
          rebase: %{branch: String.t(), head: String.t(), upstream: String.t()} | nil,
          moved: [move()],
          tip: String.t() | nil,
          resumes: non_neg_integer()
        }

  defstruct [
    :id,
    :command,
    :path,
    :branch,
    steps: [],
    next: 0,
    status: :running,
    rebase: nil,
    moved: [],
    tip: nil,
    resumes: 0
  ]

  @doc "Returns the state file of the repository, `vf-composite.json` in its common git directory."
  @spec read(Repo.t()) :: {:ok, t() | nil} | {:error, FlowError.t()}
  def read(%Repo{} = repo) do
    with {:ok, file} <- file(repo) do
      case File.read(file) do
        {:ok, text} -> decode_or_refuse(text)
        {:error, :enoent} -> {:ok, nil}
        {:error, reason} -> {:error, FlowError.failed("could not read the composite run", reason)}
      end
    end
  end

  @doc "Writes the state of the run. The write is a rename of a temporary file, so a reader sees all of it or none."
  @spec write(Repo.t(), t()) :: :ok | {:error, FlowError.t()}
  def write(%Repo{} = repo, %__MODULE__{} = state) do
    with {:ok, file} <- file(repo),
         tmp = file <> ".tmp",
         :ok <- write_file(tmp, encode(state)) do
      rename(tmp, file)
    end
  end

  @doc "Removes the state file. A file that is not there is removed already."
  @spec delete(Repo.t()) :: :ok | {:error, FlowError.t()}
  def delete(%Repo{} = repo) do
    with {:ok, file} <- file(repo) do
      _removed = File.rm(file)
      :ok
    end
  end

  @doc "Returns the JSON text of a state."
  @spec encode(t()) :: String.t()
  def encode(%__MODULE__{} = state) do
    %{
      "v" => @version,
      "id" => state.id,
      "command" => state.command,
      "path" => state.path,
      "branch" => state.branch,
      "steps" => Enum.map(state.steps, &encode_step/1),
      "next" => state.next,
      "status" => encode_status(state.status),
      "rebase" => encode_rebase(state.rebase),
      "moved" => Enum.map(state.moved, &encode_move/1),
      "tip" => state.tip,
      "resumes" => state.resumes
    }
    |> JSON.encode!()
  end

  @doc "Returns the state that `text` holds, or `{:error, :corrupt}` when it does not decode to a state."
  @spec decode(String.t()) :: {:ok, t()} | {:error, :corrupt}
  def decode(text) do
    case JSON.decode(text) do
      {:ok, %{"v" => @version} = map} -> from_map(map)
      _other -> {:error, :corrupt}
    end
  end

  defp decode_or_refuse(text) do
    case decode(text) do
      {:ok, state} ->
        {:ok, state}

      {:error, :corrupt} ->
        {:error,
         FlowError.refused(
           "the state of the composite run is corrupt: remove vf-composite.json from the git directory"
         )}
    end
  end

  defp file(repo) do
    with {:ok, output} <- Store.run(repo, ["rev-parse", "--git-common-dir"]) do
      {:ok, Path.join(Path.expand(String.trim(output), repo.root), @state_file)}
    end
  end

  defp write_file(path, text) do
    case File.write(path, text) do
      :ok -> :ok
      {:error, reason} -> {:error, FlowError.failed("could not write the composite run", reason)}
    end
  end

  defp rename(from, to) do
    case File.rename(from, to) do
      :ok -> :ok
      {:error, reason} -> {:error, FlowError.failed("could not write the composite run", reason)}
    end
  end

  defp from_map(map) do
    with {:ok, command} <- string(map, "command"),
         {:ok, id} <- string(map, "id"),
         {:ok, path} <- string(map, "path"),
         {:ok, branch} <- optional_string(map, "branch"),
         {:ok, steps} <- list(map, "steps", &decode_step/1),
         {:ok, next} <- count(map, "next"),
         {:ok, resumes} <- count(map, "resumes"),
         {:ok, status} <- decode_status(map["status"]),
         {:ok, rebase} <- decode_rebase(map["rebase"]),
         {:ok, moved} <- list(map, "moved", &decode_move/1),
         {:ok, tip} <- optional_string(map, "tip"),
         :ok <- within(next, steps) do
      {:ok,
       %__MODULE__{
         id: id,
         command: command,
         path: path,
         branch: branch,
         steps: steps,
         next: next,
         status: status,
         rebase: rebase,
         moved: moved,
         tip: tip,
         resumes: resumes
       }}
    end
  end

  defp encode_step({:fetch}), do: ["fetch"]
  defp encode_step({:merge_ff, branch, source}), do: ["merge_ff", branch, source]
  defp encode_step({:fast_forward, branch, source}), do: ["fast_forward", branch, source]
  defp encode_step({:rebase, base}), do: ["rebase", base]
  defp encode_step({:retest}), do: ["retest"]
  defp encode_step({:remap}), do: ["remap"]

  defp decode_step(["fetch"]), do: {:ok, {:fetch}}

  defp decode_step(["merge_ff", branch, source]) when is_binary(branch) and is_binary(source),
    do: {:ok, {:merge_ff, branch, source}}

  defp decode_step(["fast_forward", branch, source]) when is_binary(branch) and is_binary(source),
    do: {:ok, {:fast_forward, branch, source}}

  defp decode_step(["rebase", base]) when is_binary(base), do: {:ok, {:rebase, base}}
  defp decode_step(["retest"]), do: {:ok, {:retest}}
  defp decode_step(["remap"]), do: {:ok, {:remap}}
  defp decode_step(_other), do: {:error, :corrupt}

  defp encode_status(:running), do: %{"state" => "running"}

  defp encode_status({:stopped, at, continue_with}),
    do: %{"state" => "stopped", "at" => Atom.to_string(at), "continue_with" => continue_with}

  defp decode_status(%{"state" => "running"}), do: {:ok, :running}

  defp decode_status(%{"state" => "stopped", "at" => at, "continue_with" => continue_with})
       when is_binary(continue_with) do
    case @stop_points do
      %{^at => point} -> {:ok, {:stopped, point, continue_with}}
      _other -> {:error, :corrupt}
    end
  end

  defp decode_status(_other), do: {:error, :corrupt}

  # The count of done steps cannot pass the plan, or the run would have nothing to resume.
  defp within(next, steps) when next <= length(steps), do: :ok
  defp within(_next, _steps), do: {:error, :corrupt}

  defp encode_rebase(nil), do: nil

  defp encode_rebase(%{branch: branch, head: head, upstream: upstream}),
    do: %{"branch" => branch, "head" => head, "upstream" => upstream}

  defp decode_rebase(nil), do: {:ok, nil}

  defp decode_rebase(%{"branch" => branch, "head" => head, "upstream" => upstream})
       when is_binary(branch) and is_binary(head) and is_binary(upstream),
       do: {:ok, %{branch: branch, head: head, upstream: upstream}}

  defp decode_rebase(_other), do: {:error, :corrupt}

  defp encode_move(%{ref: ref, before: before, after: new}),
    do: %{"ref" => ref, "before" => before, "after" => new}

  defp decode_move(%{"ref" => ref, "before" => before, "after" => new})
       when is_binary(ref) and is_binary(before) and is_binary(new),
       do: {:ok, %{ref: ref, before: before, after: new}}

  defp decode_move(_other), do: {:error, :corrupt}

  defp string(map, key) do
    case map do
      %{^key => value} when is_binary(value) and value != "" -> {:ok, value}
      _other -> {:error, :corrupt}
    end
  end

  defp optional_string(map, key) do
    case map do
      %{^key => nil} -> {:ok, nil}
      %{^key => value} when is_binary(value) -> {:ok, value}
      _other -> {:error, :corrupt}
    end
  end

  defp count(map, key) do
    case map do
      %{^key => value} when is_integer(value) and value >= 0 -> {:ok, value}
      _other -> {:error, :corrupt}
    end
  end

  defp list(map, key, decode) do
    case map do
      %{^key => values} when is_list(values) -> decode_all(values, decode)
      _other -> {:error, :corrupt}
    end
  end

  defp decode_all(values, decode) do
    Enum.reduce_while(values, {:ok, []}, fn value, {:ok, acc} ->
      case decode.(value) do
        {:ok, decoded} -> {:cont, {:ok, [decoded | acc]}}
        {:error, :corrupt} -> {:halt, {:error, :corrupt}}
      end
    end)
    |> case do
      {:ok, decoded} -> {:ok, Enum.reverse(decoded)}
      error -> error
    end
  end
end
