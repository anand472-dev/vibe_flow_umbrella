defmodule Vf.CLI.Tag.Manifest do
  @moduledoc """
  Reads the Mix files that `vf tag --check` compares: the `project` of a `mix.exs` (its app, its
  version and its dependencies) and the entries of a `mix.lock`. The text is parsed as Elixir
  code and never evaluated, so a file that does not parse is an `:error`, not a crash.
  """

  @type dep :: %{name: String.t(), version: String.t() | nil, local: boolean()}
  @type project :: %{app: String.t() | nil, version: String.t() | nil, deps: [dep()]}

  @doc """
  Reads a `mix.exs`. `app` and `version` are the literal values of the `project` keyword, or nil
  when the value is not a literal. `deps` lists each dependency, with its version literal (or nil)
  and whether it is local, which is a path dependency or an umbrella (`in_umbrella`) dependency.
  """
  @spec project(String.t()) :: {:ok, project()} | :error
  def project(text) do
    case parse(text) do
      {:ok, ast} ->
        body = find(ast, &project_body/1) || []

        {:ok,
         %{
           app: literal_atom(keyword(body, :app)),
           version: literal_string(keyword(body, :version)),
           deps: ast |> deps() |> Enum.flat_map(&dep/1)
         }}

      {:error, _reason} ->
        :error
    end
  end

  @doc """
  Reads a `mix.lock`: the `{package, version}` of each hex entry. Git entries have no version and
  are left out. The text must be a map literal, as Mix writes it.
  """
  @spec lock(String.t()) :: {:ok, [{String.t(), String.t()}]} | :error
  def lock(text) do
    case parse(text) do
      {:ok, {:%{}, _meta, pairs}} -> {:ok, Enum.flat_map(pairs, &hex_entry/1)}
      _other -> :error
    end
  end

  # Quoted keys such as `"jason": ...` are how Mix writes a lock. The tokenizer's hint about them
  # is not for the user, so the parser emits no warnings.
  defp parse(text), do: Code.string_to_quoted(text, emit_warnings: false)

  # The first node of the tree that `fun` names, or nil. `fun` returns nil for other nodes.
  defp find(ast, fun) do
    {_ast, found} =
      Macro.prewalk(ast, nil, fn node, acc ->
        {node, acc || fun.(node)}
      end)

    found
  end

  defp project_body({:def, _meta, [{:project, _, _}, [do: body]]}), do: body
  defp project_body(_node), do: nil

  defp deps(ast) do
    case find(ast, &deps_body/1) do
      body when is_list(body) -> body
      _none -> []
    end
  end

  defp deps_body({kind, _meta, [{:deps, _, _}, [do: body]]}) when kind in [:def, :defp], do: body
  defp deps_body(_node), do: nil

  defp dep({name, opts}) when is_atom(name) and is_list(opts), do: [entry(name, [], opts)]

  defp dep({name, version}) when is_atom(name) and is_binary(version),
    do: [entry(name, [version], [])]

  defp dep({:{}, _meta, [name | rest]}) when is_atom(name) do
    opts = Enum.find(rest, [], &is_list/1)
    [entry(name, Enum.filter(rest, &is_binary/1), opts)]
  end

  defp dep(_entry), do: []

  defp entry(name, positional, opts) do
    %{
      name: Atom.to_string(name),
      version: List.first(positional) || literal_string(keyword(opts, :version)),
      local: Keyword.has_key?(opts, :path) or keyword(opts, :in_umbrella) == true
    }
  end

  # Mix writes the package names as atom keys, as in `"bunt": {:hex, :bunt, "1.0.0", ...}`.
  defp hex_entry({name, {:{}, _meta, [:hex, _package, version | _rest]}})
       when is_atom(name) and is_binary(version),
       do: [{Atom.to_string(name), version}]

  defp hex_entry(_pair), do: []

  defp keyword(list, key) when is_list(list) do
    case List.keyfind(list, key, 0) do
      {^key, value} -> value
      nil -> nil
    end
  end

  defp keyword(_other, _key), do: nil

  defp literal_atom(atom) when is_atom(atom) and not is_nil(atom), do: Atom.to_string(atom)
  defp literal_atom(_other), do: nil

  defp literal_string(text) when is_binary(text), do: text
  defp literal_string(_other), do: nil
end
