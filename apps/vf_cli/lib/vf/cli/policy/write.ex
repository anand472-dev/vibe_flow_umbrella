defmodule Vf.CLI.Policy.Write do
  @moduledoc """
  `vf policy set`, `vf policy add` and `vf policy unset`: the writes of the user policy file. They are
  plain commands, not pipeline actions, so a write records nothing in the spool.

  The file is the user policy file in the user config directory: `vibeflow.json`, or `vf.json` when
  only that name exists, and `vibeflow.json` when neither does (ADR-E12). Both names existing is
  refused, as the reader refuses it. The reader takes the policy from the object that the repository's
  namespace names, so a write needs that namespace and is refused outside a repository that has one.
  The key and the value are checked against the key table before anything is read or written.

  A write changes only the key it names. The file is read as it is, the key is dropped wherever it
  sits and set at its nested path, and the rest of the document is written back unchanged, so nested
  objects, the namespace's `sinks` and the other namespaces are kept. The file is replaced by a rename
  of a synced temporary file in the same directory.

  Writing is not part of `vf_config`, which reads the policy and writes no file.
  """

  alias Vf.Config
  alias Vf.Config.{Document, Files, Key}
  alias Vf.Pipeline.Repo

  @usage %{"set" => "set KEY VALUE", "add" => "add KEY VALUE", "unset" => "unset KEY"}

  @doc """
  Runs `vf policy set`, `add` or `unset`, with argv `["policy", verb | args]`, in `cwd` with `env`.
  Returns `{exit, stdout, stderr}`. The exit is 0 when the file is written, when `add` finds the value
  in the list, and when `unset` finds nothing to remove. It is 2 for any other outcome, and the file is
  then not changed.
  """
  @spec run([String.t()], Path.t(), %{String.t() => String.t()}) ::
          {0 | 2, String.t(), String.t()}
  def run(["policy", verb | args], cwd, env) do
    case change(verb, args, cwd, env) do
      :ok -> {0, "", ""}
      {:say, text} -> {0, text, ""}
      {:error, message} -> {2, "", "vf policy #{verb}: #{message}\n"}
    end
  end

  defp change(verb, args, cwd, env) do
    with {:ok, op, key, text} <- parse(verb, args),
         {:ok, spec} <- lookup(key),
         {:ok, raw} <- parsed(op, key, spec, text),
         {:ok, namespace} <- namespace(cwd, env),
         {:ok, path} <- target(env),
         {:ok, document, object} <- read(path, namespace),
         {:ok, object} <- edit(op, spec, key, raw, object) do
      store(path, namespace, document, object)
    end
  end

  defp parse("set", [key, text]), do: {:ok, :set, key, text}
  defp parse("add", [key, text]), do: {:ok, :add, key, text}
  defp parse("unset", [key]), do: {:ok, :unset, key, nil}
  defp parse(verb, _args), do: {:error, "usage: #{@usage[verb]}"}

  defp lookup(key) do
    case Key.lookup(key) do
      {:ok, spec} -> {:ok, spec}
      :error -> {:error, "unknown key #{key}"}
    end
  end

  # The raw value a form writes: a set parses its text and validates it, and an add takes the text as
  # one element of the list.
  defp parsed(:set, key, spec, text) do
    with {:ok, raw} <- Key.from_string(spec, text),
         {:ok, _value} <- Key.validate(spec, raw) do
      {:ok, raw}
    else
      {:error, reason} -> invalid(key, reason)
    end
  end

  defp parsed(:add, _key, %{type: type}, text) when type in [:list_str, :list_regex],
    do: {:ok, text}

  defp parsed(:add, key, _spec, _text), do: {:error, "#{key} is not a list key"}
  defp parsed(:unset, _key, _spec, _text), do: {:ok, nil}

  defp namespace(cwd, env) do
    case Config.namespace(Repo.discover(cwd, env), env) do
      {:ok, nil} ->
        {:error,
         "no namespace: the user file is read for a repository's namespace; set one with vf init --namespace NAME"}

      {:ok, namespace} ->
        {:ok, namespace}

      {:error, reason} ->
        reader_error(reason)
    end
  end

  # The one user file that exists is the one written, and vibeflow.json when neither does. Both is
  # refused, as the reader refuses it.
  defp target(env) do
    path = Config.user_file(env)
    vf_path = Path.join(Path.dirname(path), "vf.json")

    cond do
      not File.exists?(vf_path) -> {:ok, path}
      not File.exists?(path) -> {:ok, vf_path}
      true -> {:error, "both #{path} and #{vf_path} exist; keep only one of them"}
    end
  end

  # The document, and the object that the namespace names in it. A missing file holds no object.
  defp read(path, namespace) do
    case Files.read_json(path) do
      {:ok, document} -> object(document || %{}, namespace, path)
      {:error, reason} -> reader_error(reason)
    end
  end

  defp object(document, namespace, path) do
    case Map.get(document, namespace, %{}) do
      %{} = object -> {:ok, document, object}
      _other -> reader_error({:invalid, path, "the #{namespace} object must be a JSON object"})
    end
  end

  defp edit(:set, _spec, key, raw, object), do: {:ok, put(object, key, raw)}

  defp edit(:unset, _spec, key, _raw, object) do
    if Map.has_key?(current(object), key),
      do: {:ok, drop(object, key)},
      else: {:say, "#{key} is not set in the user file; nothing to unset\n"}
  end

  # The list starts from the value the user file holds, or from the key's default when it holds none.
  defp edit(:add, spec, key, text, object) do
    case Key.validate(spec, Map.get_lazy(current(object), key, fn -> spec.default end)) do
      {:ok, {:list, values}} -> append(spec, key, text, values, object)
      {:error, reason} -> invalid(key, reason)
    end
  end

  # A value that the list already holds is left alone: the exit is 0 and nothing is written.
  defp append(spec, key, text, values, object) do
    if text in values do
      :ok
    else
      list = values ++ [text]

      case Key.validate(spec, list) do
        {:ok, _value} -> {:ok, put(object, key, list)}
        {:error, reason} -> invalid(key, reason)
      end
    end
  end

  # The policy pairs of a namespace object, as the reader reads them: nested objects are flattened.
  defp current(object), do: Map.new(Document.pairs(object, ["sinks"]))

  # Removes the key from an object, in its dotted form and its nested form at any depth. Every other
  # entry is kept as it is.
  defp drop(object, key, prefix \\ nil) do
    Enum.reduce(object, %{}, fn {name, value}, kept ->
      full = if prefix, do: prefix <> "." <> name, else: name

      cond do
        full == key ->
          kept

        is_map(value) and String.starts_with?(key, full <> ".") ->
          Map.put(kept, name, drop(value, key, full))

        true ->
          Map.put(kept, name, value)
      end
    end)
  end

  defp put(object, key, value), do: insert(drop(object, key), key, value)

  # Sets the key at its nested path, through the objects that the file has, and creates the objects it
  # lacks. Where an entry on the path is a scalar, the rest of the key stays one dotted key.
  defp insert(object, key, value) do
    case String.split(key, ".", parts: 2) do
      [head, rest] ->
        case Map.fetch(object, head) do
          {:ok, %{} = child} -> Map.put(object, head, insert(child, rest, value))
          :error -> Map.put(object, head, insert(%{}, rest, value))
          {:ok, _scalar} -> Map.put(object, key, value)
        end

      [_leaf] ->
        Map.put(object, key, value)
    end
  end

  defp store(path, namespace, document, object) do
    write(path, JSON.encode!(Map.put(document, namespace, object)))
  end

  # The temporary file is in the same directory, so the rename stays on one file system. It is synced
  # before the rename, so a crash leaves the old file or the new one, never a partial one.
  defp write(path, text) do
    dir = Path.dirname(path)
    tmp = Path.join(dir, ".#{Path.basename(path)}.#{System.unique_integer([:positive])}.tmp")

    with :ok <- File.mkdir_p(dir),
         {:ok, io} <- File.open(tmp, [:write, :exclusive, :binary]),
         :ok <- IO.binwrite(io, text),
         :ok <- :file.sync(io),
         :ok <- File.close(io),
         :ok <- File.rename(tmp, path) do
      :ok
    else
      {:error, reason} ->
        File.rm(tmp)
        {:error, "cannot write #{path}: #{:file.format_error(reason)}"}
    end
  end

  defp invalid(key, reason), do: {:error, "#{key}: #{reason}"}

  # The reader's error, as the pipeline prints it: the tuple, inspected.
  defp reader_error(reason), do: {:error, "policy: #{inspect(reason)}"}
end
