defmodule Vf.Quality.Recipes do
  @moduledoc """
  The recipes of a repository's justfile (C08). `discover/3` reads them with
  `just --dump --dump-format json`, once per run (NFR-C08-2). `find_just/1` resolves the `just` binary
  on the PATH of an environment, as `vf doctor` does, so the caller gives the binary to the runner.
  """

  @justfiles ~w(justfile Justfile .justfile)

  @typedoc "Runs a binary with arguments, as `Vf.Exec.run/3` does. A test gives a fake here."
  @type runner :: (String.t(), [String.t()], keyword() -> Vf.Exec.result())

  @doc "Returns the path of the `just` binary on the PATH of `env`, or nil when it is not there."
  @spec find_just(%{String.t() => String.t()}) :: Path.t() | nil
  def find_just(env) do
    case :os.find_executable(~c"just", String.to_charlist(Map.get(env, "PATH", ""))) do
      false -> nil
      path -> List.to_string(path)
    end
  end

  @doc "Returns whether the repository at `root` has a justfile, under any of the names `just` reads."
  @spec justfile?(Path.t()) :: boolean()
  def justfile?(root), do: Enum.any?(@justfiles, &File.regular?(Path.join(root, &1)))

  @doc """
  Returns the names of the recipes of the justfile in `root`. `just` runs with `root` as its
  directory, through `runner`, which takes the arguments of `Vf.Exec.run/3`. A repository with no
  justfile, a `just --dump` that fails, and an output that is not a recipe list are each an error,
  with the message the command reports.
  """
  @spec discover(Path.t(), Path.t(), runner()) :: {:ok, [String.t()]} | {:error, String.t()}
  def discover(root, just, runner) do
    if justfile?(root) do
      case runner.(just, ["--dump", "--dump-format", "json"], cd: root) do
        {:ok, {json, 0}} -> names(json)
        {:ok, {output, code}} -> {:error, "just --dump exited #{code}: #{String.trim(output)}"}
        {:error, reason} -> {:error, "just --dump could not run: #{inspect(reason)}"}
      end
    else
      {:error, "no justfile in the repository"}
    end
  end

  defp names(json) do
    case JSON.decode(json) do
      {:ok, %{"recipes" => recipes}} when is_map(recipes) -> {:ok, Map.keys(recipes)}
      _other -> {:error, "just --dump gave no recipe list"}
    end
  end
end
