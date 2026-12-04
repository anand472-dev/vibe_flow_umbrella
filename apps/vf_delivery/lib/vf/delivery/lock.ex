defmodule Vf.Delivery.Lock do
  @moduledoc """
  `<state>/flush.lock`, held by a background flush so that only one runs (C05, ADR-E07).

  The lock is a file created with `O_EXCL`, so exactly one caller gets it. A lock older than five
  minutes is stale: the background budget is 30 seconds, so a live flush does not hold a lock that
  long, and the flush that made a stale lock has stopped. A stale lock is removed when it is found.
  """

  alias Vf.Delivery.Files

  @name "flush.lock"
  @stale_seconds 300

  @doc "Takes the lock in `state_dir`. Returns `:held` when a live flush holds it."
  @spec acquire(Path.t()) :: :ok | :held | {:error, {:io, term()}}
  def acquire(state_dir) do
    path = path(state_dir)

    with :ok <- Files.ensure_dir(state_dir) do
      if stale?(path), do: File.rm(path)
      create(path)
    end
  end

  @doc "True when a live flush holds the lock in `state_dir`."
  @spec held?(Path.t()) :: boolean()
  def held?(state_dir) do
    path = path(state_dir)
    File.exists?(path) and not stale?(path)
  end

  @doc "Releases the lock in `state_dir`. Releasing a lock that is not held does nothing."
  @spec release(Path.t()) :: :ok
  def release(state_dir) do
    _ = File.rm(path(state_dir))
    :ok
  end

  defp create(path) do
    case File.open(path, [:write, :exclusive]) do
      {:ok, io} ->
        File.close(io)
        :ok

      {:error, :eexist} ->
        :held

      {:error, reason} ->
        {:error, {:io, reason}}
    end
  end

  defp stale?(path) do
    case File.stat(path, time: :posix) do
      {:ok, %File.Stat{mtime: mtime}} -> System.os_time(:second) - mtime > @stale_seconds
      {:error, _reason} -> false
    end
  end

  defp path(state_dir), do: Path.join(state_dir, @name)
end
