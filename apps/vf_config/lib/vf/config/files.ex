defmodule Vf.Config.Files do
  @moduledoc """
  Reads policy files: the repository policy file and the user file. A missing file
  is not an error (design A3). Decode errors name the file, and give a line and a
  column when the decoder reports a position.

  A policy file may carry the vibeflow name, which vf writes, or the vf name, which vf
  also reads (ADR-E12, exception). Only one of the names may exist in a place.
  """

  @root_file ".vibeflow.json"
  @root_vf_file ".vf.json"
  @subdir_file ".config/vibeflow.json"
  @subdir_vf_file ".config/vf.json"
  @user_file "vibeflow.json"
  @user_vf_file "vf.json"

  @doc """
  The places a repository policy file may be, under either name: the vibeflow name and
  the vf name at the root, then in `.config`. Only one of them may exist.
  """
  @spec candidates() :: [String.t()]
  def candidates, do: [@root_file, @root_vf_file, @subdir_file, @subdir_vf_file]

  @doc "The name vf writes for the repository policy file. It is `.vibeflow.json` at the root."
  @spec repository_name() :: String.t()
  def repository_name, do: @root_file

  @doc """
  Returns the user file path (design A9): `$XDG_CONFIG_HOME/vibeflow.json` when
  `XDG_CONFIG_HOME` is set and not empty, otherwise `~/.config/vibeflow.json`. This is
  the name vf writes. `read_user/1` also reads the vf name in the same directory.
  """
  @spec user_file(%{String.t() => String.t()}) :: Path.t()
  def user_file(env) do
    case Map.get(env, "XDG_CONFIG_HOME", "") do
      "" -> Path.join([home(env), ".config", @user_file])
      dir -> Path.join(dir, @user_file)
    end
  end

  defp home(env), do: Map.get(env, "HOME") || Map.get(env, "USERPROFILE") || System.user_home!()

  @doc """
  Reads a JSON object from a path. Returns `{:ok, nil}` when the file is missing.
  """
  @spec read_json(Path.t()) :: {:ok, map() | nil} | {:error, Vf.Config.config_error()}
  def read_json(path) do
    case File.read(path) do
      {:ok, text} -> decode_object(path, text)
      {:error, :enoent} -> {:ok, nil}
      {:error, _reason} -> {:error, {:unreadable, path}}
    end
  end

  @doc """
  Reads the user file at `path`, the path `user_file/1` returns. When the vibeflow name is
  missing, the vf name in the same directory is read. Returns `{:ok, nil}` when neither
  exists, and a precondition error when both exist.
  """
  @spec read_user(Path.t()) :: {:ok, map() | nil} | {:error, Vf.Config.config_error()}
  def read_user(path) do
    with {:ok, name} <- select(Enum.filter(user_names(path), &File.exists?/1)) do
      case name do
        nil -> {:ok, nil}
        name -> read_json(name)
      end
    end
  end

  defp user_names(path) do
    case Path.basename(path) do
      @user_file -> [path, Path.join(Path.dirname(path), @user_vf_file)]
      _other -> [path]
    end
  end

  @doc """
  Reads the repository policy file from the working tree. Returns `{:ok, nil}` when
  no candidate exists, and a precondition error when more than one exists.
  """
  @spec read_working(Path.t()) :: {:ok, nil | %{json: map()}} | {:error, Vf.Config.config_error()}
  def read_working(root) do
    names = Enum.filter(candidates(), &File.regular?(Path.join(root, &1)))

    with {:ok, name} <- select(names) do
      read_policy(name, root)
    end
  end

  defp read_policy(nil, _root), do: {:ok, nil}

  defp read_policy(name, root) do
    path = Path.join(root, name)

    case File.read(path) do
      {:ok, text} -> decode_policy(path, text)
      {:error, _reason} -> {:error, {:unreadable, path}}
    end
  end

  @doc """
  Chooses the repository policy file from the texts found at a ref. `texts` maps
  each candidate name that exists at the ref to its text.
  """
  @spec policy_from_texts(%{String.t() => String.t()}, String.t()) ::
          {:ok, nil | %{json: map()}} | {:error, Vf.Config.config_error()}
  def policy_from_texts(texts, ref) do
    with {:ok, name} <- select(Enum.filter(candidates(), &Map.has_key?(texts, &1))) do
      case name do
        nil -> {:ok, nil}
        name -> decode_policy("#{name} at #{ref}", Map.fetch!(texts, name))
      end
    end
  end

  @doc "Decodes a policy file's text. The top level must be a JSON object."
  @spec decode_object(String.t(), String.t()) :: {:ok, map()} | {:error, Vf.Config.config_error()}
  def decode_object(label, text) do
    case JSON.decode(text) do
      {:ok, %{} = object} -> {:ok, object}
      {:ok, _other} -> {:error, {:invalid, label, "the top level must be a JSON object"}}
      {:error, reason} -> {:error, {:invalid, label, describe_decode_error(text, reason)}}
    end
  end

  defp decode_policy(label, text) do
    with {:ok, json} <- decode_object(label, text) do
      {:ok, %{json: json}}
    end
  end

  defp select([]), do: {:ok, nil}
  defp select([name]), do: {:ok, name}

  defp select(names) do
    {:error, {:precondition, "both #{list(names)} exist; keep only one of them"}}
  end

  # "a and b", or "a, b and c" for three names or more.
  defp list(names) do
    {init, [last]} = Enum.split(names, -1)
    Enum.join(init, ", ") <> " and " <> last
  end

  @doc """
  Describes a JSON decode failure with its reason, and with a line and a column when
  the decoder gives a byte position.
  """
  @spec describe_decode_error(String.t(), term()) :: String.t()
  def describe_decode_error(text, reason) do
    case position(reason) do
      nil ->
        "invalid JSON: #{inspect(reason)}"

      position ->
        {line, column} = line_and_column(text, position)
        "invalid JSON at line #{line}, column #{column}: #{inspect(reason)}"
    end
  end

  defp position({_tag, position}) when is_integer(position), do: position
  defp position({_tag, position, _detail}) when is_integer(position), do: position
  defp position(_reason), do: nil

  defp line_and_column(text, position) do
    before = binary_part(text, 0, min(position, byte_size(text)))
    lines = String.split(before, "\n")
    {length(lines), byte_size(List.last(lines)) + 1}
  end
end
