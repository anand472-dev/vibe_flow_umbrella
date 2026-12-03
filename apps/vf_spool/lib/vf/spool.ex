defmodule Vf.Spool do
  @moduledoc """
  The spool (C04, ADR-E03): the directory of event segments, opened for writing or read-only,
  and the decision of who is acting.

  `open_spool/1` makes the directory, takes the writer lock, and runs the schema migration gate
  (`Vf.Schema.Spool`). Any failure is a `record_error()`, and vf must not act on one: the CLI
  exits 75 with the path in the message (I4). A lock held by another writer, or left behind by a
  crashed one, is refused the same way. It is never cleared automatically (Q1). `vf doctor` reports
  it, and it is removed by hand.

  `open_spool_read_only/1` never creates anything (I1). It is the doctor's path.

  Writes are batch frames (`Vf.Spool.Frame`): one `fsync` ends each frame, and a reader drops a torn
  tail (ADR-E03). Compaction is not built (Q3).

  `write_batch/2` is the contract the pipeline uses. `Vf.Pipeline.Spool` in `vf_pipeline` calls
  `module.write_batch(handle, batch)`. This app does not declare that behaviour, so it does not
  depend on `vf_pipeline`.

  `detect/1` decides the actor from its input alone. The caller sets the human id (Q2), and agent
  markers are never read (ADR-0004, I5).
  """

  alias Vf.Schema.{Actor, Envelope}
  alias Vf.Schema.Spool, as: SpoolSchema
  alias Vf.Spool.{ActorInput, Frame, PathEnv}

  @lock_file "writer.lock"
  @segment ["segments", "events.ndjson"]
  @markers ["CI", "VF_ACTOR"]

  defstruct [:dir, :schema_version, :lock, :sync]

  @typedoc "The call that ends each frame: `:file.sync/1` unless `open_spool/2` is given another."
  @type sync :: (term() -> :ok | {:error, term()})

  @type t :: %__MODULE__{
          dir: Path.t(),
          schema_version: non_neg_integer(),
          lock: Path.t() | nil,
          sync: sync()
        }

  @type record_error ::
          {:unwritable, Path.t(), String.t()}
          | {:newer, non_neg_integer(), non_neg_integer()}
          | {:locked, Path.t()}

  @doc "The spool directory, `<state>/spool`, for `env` on `os` (the running OS by default)."
  @spec spool_path(PathEnv.t(), PathEnv.os()) :: Path.t()
  def spool_path(%PathEnv{} = env, os \\ os_type()) do
    Path.join(PathEnv.state_dir(env, os), "spool")
  end

  @doc """
  Opens the spool for writing: makes the directory, takes the writer lock, and runs the migration
  gate. Returns a handle to close with `close/1`.

  The only option is `:sync`, the call that ends each frame in `write_batch/2`. It defaults to
  `:file.sync/1`, and it exists so a test can observe the sync (A-11) or fail it.
  """
  @spec open_spool(PathEnv.t(), sync: sync()) :: {:ok, t()} | {:error, record_error()}
  def open_spool(%PathEnv{} = env, opts \\ []) do
    dir = spool_path(env)
    sync = Keyword.get(opts, :sync, &:file.sync/1)

    with :ok <- make_dir(dir),
         {:ok, lock} <- acquire_lock(dir) do
      case SpoolSchema.migrate(dir) do
        :ok ->
          {:ok, %__MODULE__{dir: dir, schema_version: supported(), lock: lock, sync: sync}}

        {:error, reason} ->
          File.rm(lock)
          {:error, record_error(dir, reason)}
      end
    end
  end

  @doc """
  Opens the spool without creating or locking it. `{:ok, nil}` means there is no spool. Read
  operations work on the handle; `write_batch/2` refuses it with `{:error, {:read_only, dir}}`.
  """
  @spec open_spool_read_only(PathEnv.t()) :: {:ok, t() | nil} | {:error, record_error()}
  def open_spool_read_only(%PathEnv{} = env) do
    dir = spool_path(env)

    if File.dir?(dir) do
      known = supported()

      case SpoolSchema.stored_version(dir) do
        {:ok, stored} when stored > known ->
          {:error, {:newer, stored, known}}

        {:ok, stored} ->
          {:ok, %__MODULE__{dir: dir, schema_version: stored, lock: nil, sync: &:file.sync/1}}

        {:error, reason} ->
          {:error, record_error(dir, reason)}
      end
    else
      {:ok, nil}
    end
  end

  @doc "Releases the writer lock. A read-only handle has none, so closing it does nothing."
  @spec close(t()) :: :ok
  def close(%__MODULE__{lock: nil}), do: :ok

  def close(%__MODULE__{lock: lock}) do
    File.rm(lock)
    :ok
  end

  @doc """
  Writes `events` to the segment as one batch frame, and syncs it to disk before returning (ADR-E03,
  NFR-E8). Writing no events writes nothing. A read-only handle is refused with
  `{:error, {:read_only, dir}}` and writes nothing, so the caller can exit 75 instead of crashing.
  """
  @spec write_batch(t(), [Envelope.t()]) :: :ok | {:error, term()}
  def write_batch(%__MODULE__{lock: nil, dir: dir}, _events), do: {:error, {:read_only, dir}}

  def write_batch(%__MODULE__{}, []), do: :ok

  def write_batch(%__MODULE__{dir: dir, sync: sync}, events) do
    dir
    |> segment_path()
    |> File.open([:append, :binary], &write_and_sync(&1, Frame.encode(events), sync))
    |> io_result()
  end

  @doc "Every event in the spool, in order. A torn tail is dropped, and no segment means no events."
  @spec read_events(t()) :: {:ok, [Envelope.t()]} | {:error, {:io, term()} | {:malformed, term()}}
  def read_events(%__MODULE__{dir: dir}) do
    case File.read(segment_path(dir)) do
      {:ok, text} -> Frame.decode(text)
      {:error, :enoent} -> {:ok, []}
      {:error, reason} -> {:error, {:io, reason}}
    end
  end

  @doc """
  The actor for `input` (C04). The steps run in order, and the first one that names a kind wins:

    1. the explicit `--actor`, or else `VF_ACTOR`, when it is `human` or `ci`;
    2. `CI` set to `true` or `1`, which is `ci`;
    3. stdin is a terminal, which is `human`.

    A step that matched without naming a kind is still recorded in `detected_by`. The `interactive`
    field is the measured terminal state, so `false` is written when stdin is not a terminal. The
    result is never `:agent` (I5).
  """
  @spec detect(ActorInput.t()) :: Actor.t()
  def detect(%ActorInput{} = input) do
    {kind, detected_by} =
      [&flag_step/1, &ci_step/1, &tty_step/1]
      |> Enum.reduce_while({:unknown, []}, fn step, {:unknown, seen} ->
        case step.(input) do
          :skip -> {:cont, {:unknown, seen}}
          {:note, signal} -> {:cont, {:unknown, seen ++ [signal]}}
          {:win, kind, signal} -> {:halt, {kind, seen ++ [signal]}}
        end
      end)

    %Actor{kind: kind, interactive: input.stdin_is_tty, detected_by: detected_by}
  end

  @doc "The environment variables `detect/1` reads, as the golden fixture of the marker table (A-7)."
  @spec markers() :: [String.t()]
  def markers, do: @markers

  defp flag_step(%ActorInput{flag: flag}) when is_binary(flag), do: value_step(flag, "flag")

  defp flag_step(%ActorInput{env: env}) do
    case Map.fetch(env, "VF_ACTOR") do
      {:ok, value} -> value_step(value, "env:VF_ACTOR")
      :error -> :skip
    end
  end

  defp value_step("human", signal), do: {:win, :human, signal}
  defp value_step("ci", signal), do: {:win, :ci, signal}
  defp value_step(_other, signal), do: {:note, signal}

  defp ci_step(%ActorInput{env: env}) do
    if Map.get(env, "CI") in ["true", "1"], do: {:win, :ci, "env:CI"}, else: :skip
  end

  defp tty_step(%ActorInput{stdin_is_tty: true}), do: {:win, :human, "tty"}
  defp tty_step(%ActorInput{}), do: :skip

  defp supported, do: length(SpoolSchema.migrations())

  defp segment_path(dir), do: Path.join([dir | @segment])

  defp os_type do
    case :os.type() do
      # coveralls-ignore-start
      # Windows is compiled in but not run in this build (NFR-E9), so this clause runs only there.
      {:win32, _} -> :windows
      # coveralls-ignore-stop
      _other -> :unix
    end
  end

  defp make_dir(dir) do
    case File.mkdir_p(dir) do
      :ok -> :ok
      {:error, reason} -> {:error, {:unwritable, dir, to_string(reason)}}
    end
  end

  # `O_EXCL` makes the create atomic: exactly one writer gets the file.
  defp acquire_lock(dir) do
    lock = Path.join(dir, @lock_file)

    case File.open(lock, [:write, :exclusive]) do
      {:ok, io} ->
        File.close(io)
        {:ok, lock}

      {:error, :eexist} ->
        {:error, {:locked, lock}}

      {:error, reason} ->
        {:error, {:unwritable, dir, to_string(reason)}}
    end
  end

  defp record_error(dir, {:corrupt, _contents}) do
    {:unwritable, dir, "the schema file is corrupt"}
  end

  defp record_error(dir, {:io, reason}), do: {:unwritable, dir, inspect(reason)}
  defp record_error(_dir, {:newer, found, supported}), do: {:newer, found, supported}

  # A failed write or sync returns its error as the value of the File.open/3 call, which io_result/1
  # maps to {:io, reason}. The sync is the handle's seam, so a test can make it fail.
  defp write_and_sync(io, text, sync) do
    with :ok <- IO.binwrite(io, text), do: sync.(io)
  end

  defp io_result({:ok, :ok}), do: :ok
  defp io_result({:ok, {:error, reason}}), do: {:error, {:io, reason}}
  defp io_result({:error, reason}), do: {:error, {:io, reason}}
end
