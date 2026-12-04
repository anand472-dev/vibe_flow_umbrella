defmodule Vf.Delivery.Files do
  @moduledoc """
  The file writes of delivery.

  `append/2` adds whole lines to a sink's file and syncs the file before it returns (ADR-E02). The
  sink's ack is that sync. `replace/2` writes a whole document to a temporary file, syncs it, and
  renames it over the old one (ADR-E14), so a crash keeps the old document or the new one, never half
  of each.
  """

  @doc "Creates `dir` and its parents, when they do not exist."
  @spec ensure_dir(Path.t()) :: :ok | {:error, {:io, term()}}
  def ensure_dir(dir) do
    case File.mkdir_p(dir) do
      :ok -> :ok
      {:error, reason} -> {:error, {:io, reason}}
    end
  end

  @doc "Appends each of `lines` to `path` as one line, then syncs. No lines writes nothing and creates no file."
  @spec append(Path.t(), [String.t()]) :: :ok | {:error, {:io, term()}}
  def append(_path, []), do: :ok

  def append(path, lines) do
    write(path, [:append, :binary], Enum.map(lines, &[&1, "\n"]))
  end

  @doc "Replaces the document at `path` with `text`, atomically: a temporary file is synced and renamed over it."
  @spec replace(Path.t(), String.t()) :: :ok | {:error, {:io, term()}}
  def replace(path, text) do
    tmp = path <> ".tmp"

    with :ok <- write(tmp, [:write, :binary], text) do
      rename(tmp, path)
    end
  end

  defp write(path, modes, data) do
    with :ok <- ensure_dir(Path.dirname(path)) do
      path |> File.open(modes, &write_and_sync(&1, data)) |> io_result()
    end
  end

  defp write_and_sync(io, data) do
    with :ok <- IO.binwrite(io, data), do: :file.sync(io)
  end

  # The open, the write and the sync each fail with a reason of their own, and all three are tagged {:io, reason}.
  defp io_result({:ok, result}), do: io_result(result)
  defp io_result(:ok), do: :ok
  defp io_result({:error, reason}), do: {:error, {:io, reason}}

  defp rename(from, to) do
    case File.rename(from, to) do
      :ok -> :ok
      {:error, reason} -> {:error, {:io, reason}}
    end
  end
end
