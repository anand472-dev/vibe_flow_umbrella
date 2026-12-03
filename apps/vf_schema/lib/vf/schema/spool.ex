defmodule Vf.Schema.Spool do
  @moduledoc """
  The spool schema: the ordered, append-only migration list (I2) and the schema version file.

  The spool directory holds the event segments (ADR-E03). Its schema version is one decimal
  number and a newline, in `<spool>/schema`. The version is the number of migrations that have
  run, so a fresh spool at version `n` has run the first `n` entries of `migrations/0`.

  ## Migrations

  Entry `n` (counted from 0) is `{name, steps}` and takes the version from `n` to `n + 1`. Steps
  are `{:mkdir, path}`, relative to the spool directory. Entries 1 to 3 have no steps on the
  spool directory. Their tables are JSON documents under `<state>/sink-state/` and
  `<state>/state/` (ADR-E14), created on first write. They still raise the version, so an older
  build refuses to write a spool that holds them.

  ## Operations

    * `migrate/1` creates the missing layout, then writes the version. Running it again
      changes nothing (I3).
    * A spool whose version is newer than this build is never written (I4). `migrate/1`
      refuses it, and `check_version/1` reports it as `:newer`.
    * The version file is replaced atomically: it is written to `schema.tmp`, synced with
      `:file.sync/1`, then renamed over `schema`.

  A missing version file means version 0. A version file that is not one non-negative integer
  is `{:error, {:corrupt, contents}}`. A failed file operation is `{:error, {:io, reason}}`.

  C01 names no `SchemaError` variants. The three shapes above are chosen here.
  """

  @schema_file "schema"

  @migrations [
    {"events", [{:mkdir, "segments"}]},
    {"sink_state", []},
    {"attested", []},
    {"reconcile_state", []}
  ]

  @supported length(@migrations)

  @typedoc "One migration: its name, and the steps it runs on the spool directory."
  @type migration :: {String.t(), [{:mkdir, Path.t()}]}

  @typedoc "Why a spool could not be read or migrated."
  @type schema_error ::
          {:newer, stored :: non_neg_integer(), supported :: pos_integer()}
          | {:corrupt, binary()}
          | {:io, File.posix()}

  @doc "The ordered, append-only migrations. Entry `n` takes the version from `n` to `n + 1`."
  @spec migrations() :: [migration()]
  def migrations, do: @migrations

  @doc """
  Brings the spool directory at `path` to this build's schema version, creating the directory
  when it is missing. Running it again changes nothing (I3). A newer spool is refused and left
  as it is (I4).
  """
  @spec migrate(Path.t()) :: :ok | {:error, schema_error()}
  def migrate(path) do
    case read_version(path) do
      {:error, _} = error -> error
      {:ok, stored} when stored > @supported -> {:error, {:newer, stored, @supported}}
      {:ok, @supported} -> :ok
      {:ok, stored} -> upgrade(path, stored)
    end
  end

  @doc """
  Compares the schema version at `path` with this build. `:older` means `migrate/1` must run,
  `:current` means nothing needs to run, and `:newer` means this build must not write.
  """
  @spec check_version(Path.t()) :: {:ok, :older | :current | :newer} | {:error, schema_error()}
  def check_version(path) do
    with {:ok, stored} <- read_version(path) do
      cond do
        stored < @supported -> {:ok, :older}
        stored == @supported -> {:ok, :current}
        true -> {:ok, :newer}
      end
    end
  end

  @doc """
  The schema version stored at `path`, without changing anything. A missing version file is 0.
  Read-only callers use it to see a spool's version before deciding anything.

  It is public and part of this app's API. The frozen spec's list does not name it, and the
  owner kept it public (decided 2026-12-03).
  """
  @spec stored_version(Path.t()) :: {:ok, non_neg_integer()} | {:error, schema_error()}
  def stored_version(path), do: read_version(path)

  defp read_version(path) do
    case File.read(Path.join(path, @schema_file)) do
      {:ok, contents} -> parse_version(contents)
      {:error, :enoent} -> {:ok, 0}
      error -> io(error)
    end
  end

  defp parse_version(contents) do
    case Integer.parse(String.trim(contents)) do
      {version, ""} when version >= 0 -> {:ok, version}
      _ -> {:error, {:corrupt, contents}}
    end
  end

  defp upgrade(path, stored) do
    steps = @migrations |> Enum.drop(stored) |> Enum.flat_map(fn {_name, steps} -> steps end)

    with :ok <- io(File.mkdir_p(path)),
         :ok <- run_steps(path, steps) do
      write_version(path, @supported)
    end
  end

  defp run_steps(path, steps) do
    Enum.reduce_while(steps, :ok, fn {:mkdir, relative}, :ok ->
      case io(File.mkdir_p(Path.join(path, relative))) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp write_version(path, version) do
    target = Path.join(path, @schema_file)
    temp = target <> ".tmp"

    io(
      with {:ok, file} <- File.open(temp, [:write, :binary]),
           :ok <- IO.binwrite(file, "#{version}\n"),
           :ok <- :file.sync(file),
           :ok <- File.close(file) do
        File.rename(temp, target)
      end
    )
  end

  defp io(:ok), do: :ok
  defp io({:error, reason}), do: {:error, {:io, reason}}
end
