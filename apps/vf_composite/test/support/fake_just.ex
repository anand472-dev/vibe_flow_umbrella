defmodule Vf.Composite.FakeJust do
  @moduledoc """
  A `just` stand-in for the composite tests (test-only). It is a shell script: `--dump` prints the recipes
  it was given as the JSON that `just --dump --dump-format json` prints, and each recipe prints its name,
  then exits with the code given for it. Writing the script again with other codes changes the next run.
  """

  @doc "Writes the script into `dir` as `just`, executable, and returns its path. `codes` maps a recipe to its exit code."
  @spec write!(Path.t(), %{String.t() => non_neg_integer()}) :: Path.t()
  def write!(dir, codes), do: put!(dir, script(codes))

  @doc "Writes a `just` whose `--dump` fails, so the justfile cannot be read. Returns its path."
  @spec broken!(Path.t()) :: Path.t()
  def broken!(dir) do
    put!(dir, """
    #!/bin/sh
    echo "error: cannot read the justfile" >&2
    exit 1
    """)
  end

  defp put!(dir, text) do
    File.mkdir_p!(dir)
    path = Path.join(dir, "just")
    File.write!(path, text)
    File.chmod!(path, 0o755)
    path
  end

  defp script(codes) do
    dump = JSON.encode!(%{"recipes" => Map.new(Map.keys(codes), &{&1, %{}})})

    cases =
      for {name, code} <- codes,
          do: "  #{name}) echo \"ran #{name}\"; exit #{code} ;;\n"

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
