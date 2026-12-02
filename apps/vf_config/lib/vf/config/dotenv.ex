defmodule Vf.Config.Dotenv do
  @moduledoc """
  Reads the repository's `.env` file (design §10, A8): `KEY=VALUE` lines, a `#` at
  the start of a line for a comment, and an optional single or double quote around
  the value. There is no `export` keyword and no interpolation.
  """

  @doc "Loads `<root>/.env`. A missing file gives an empty map (design A3)."
  @spec load(Path.t()) :: {:ok, %{String.t() => String.t()}} | {:error, Vf.Config.config_error()}
  def load(root) do
    path = Path.join(root, ".env")

    case File.read(path) do
      {:ok, text} -> parse_file(path, text)
      {:error, :enoent} -> {:ok, %{}}
      {:error, _reason} -> {:error, {:unreadable, path}}
    end
  end

  @doc "Parses the text of a `.env` file into a map of variable names to values."
  @spec parse(String.t()) :: {:ok, %{String.t() => String.t()}} | {:error, String.t()}
  def parse(text) do
    text
    |> String.split(["\r\n", "\n"])
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, %{}}, fn {line, number}, {:ok, vars} ->
      case parse_line(String.trim(line)) do
        :blank -> {:cont, {:ok, vars}}
        {:ok, name, value} -> {:cont, {:ok, Map.put(vars, name, value)}}
        :error -> {:halt, {:error, "line #{number}: expected KEY=VALUE"}}
      end
    end)
  end

  defp parse_file(path, text) do
    case parse(text) do
      {:ok, vars} -> {:ok, vars}
      {:error, message} -> {:error, {:invalid, path, message}}
    end
  end

  defp parse_line(""), do: :blank
  defp parse_line("#" <> _comment), do: :blank

  defp parse_line(line) do
    with [name, value] <- String.split(line, "=", parts: 2),
         name = String.trim(name),
         true <- Regex.match?(~r/^[A-Za-z_][A-Za-z0-9_]*$/, name) do
      {:ok, name, unquote_value(String.trim(value))}
    else
      _invalid -> :error
    end
  end

  defp unquote_value(value) do
    quote_char = String.first(value)

    if byte_size(value) >= 2 and quote_char in ["\"", "'"] and String.last(value) == quote_char do
      String.slice(value, 1..-2//1)
    else
      value
    end
  end
end
