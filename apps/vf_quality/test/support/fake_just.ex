defmodule Vf.Quality.FakeJust do
  @moduledoc """
  A `just` stand-in for the tests (test-only). It is a shell script: `--dump` prints the recipes it was
  given as the JSON that `just --dump --dump-format json` prints, and each recipe prints its name and
  `VF_CONTEXT`, then exits with the code given for it.
  """

  @doc "Writes the script into `dir` as `just`, executable, and returns its path. `codes` maps a recipe to its exit code."
  @spec write!(Path.t(), %{String.t() => non_neg_integer()}) :: Path.t()
  def write!(dir, codes) do
    File.mkdir_p!(dir)
    path = Path.join(dir, "just")
    File.write!(path, script(codes))
    File.chmod!(path, 0o755)
    path
  end

  defp script(codes) do
    dump = JSON.encode!(%{"recipes" => Map.new(Map.keys(codes), &{&1, %{}})})

    cases =
      for {name, code} <- codes,
          do: "  #{name}) echo \"ran #{name} in $VF_CONTEXT\"; exit #{code} ;;\n"

    """
    #!/bin/sh
    if [ "$1" = "--dump" ]; then
      printf '%s' '#{dump}'
      exit 0
    fi
    case "$1" in
    #{cases}  *) echo "no recipe $1" >&2; exit 1 ;;
    esac
    """
  end
end
