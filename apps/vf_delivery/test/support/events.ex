defmodule Vf.Delivery.TestEvents do
  @moduledoc """
  Builders of envelopes and spools for the delivery tests (test only). A spool is written through
  `Vf.Spool`, so every test reads back what the real spool holds.
  """

  alias Vf.Schema.{Actor, Envelope, Kinds, UUID}
  alias Vf.Spool
  alias Vf.Spool.PathEnv

  @doc "A debug envelope, with `n` in its payload."
  @spec debug(integer()) :: Envelope.t()
  def debug(n), do: envelope({:debug, %Kinds.Debug{fields: %{"n" => n}}})

  @doc "A waka envelope: one heartbeat, with `n` in its entity."
  @spec waka(integer()) :: Envelope.t()
  def waka(n) do
    envelope(
      {:waka,
       %Kinds.Waka{
         entity: "file-#{n}.ex",
         type: :file,
         time: 1_700_000_000.0 + n,
         category: :coding,
         plugin: "vf/0.5.0",
         vf: %{"n" => n}
       }}
    )
  end

  @doc "A trace envelope, with an OTLP payload that has no spans."
  @spec trace(integer()) :: Envelope.t()
  def trace(n) do
    envelope(
      {:trace,
       %Kinds.Trace{
         command: "debug",
         exit_code: 0,
         duration_ms: n,
         traces: %{"resourceSpans" => []},
         logs: %{"resourceLogs" => []},
         metrics: %{"resourceMetrics" => []}
       }}
    )
  end

  @doc "Writes `events` to the spool under `state_dir` as one batch, then releases the writer lock."
  @spec write(Path.t(), [Envelope.t()]) :: :ok
  def write(state_dir, events) do
    {:ok, spool} = Spool.open_spool(%PathEnv{vf_state_dir: state_dir})
    :ok = Spool.write_batch(spool, events)
    :ok = Spool.close(spool)
  end

  @doc "The read-only handle of the spool under `state_dir`. The spool must exist."
  @spec spool(Path.t()) :: Spool.t()
  def spool(state_dir) do
    {:ok, spool} = Spool.open_spool_read_only(%PathEnv{vf_state_dir: state_dir})
    spool
  end

  @doc "The ids of `events`, in order."
  @spec ids([Envelope.t()]) :: [String.t()]
  def ids(events), do: Enum.map(events, & &1.id)

  defp envelope({kind, payload}) do
    now = DateTime.truncate(DateTime.utc_now(), :millisecond)

    %Envelope{
      v: 1,
      id: UUID.v7(),
      ts: now,
      recorded_at: now,
      seq: 0,
      kind: kind,
      machine: "machine-test",
      actor: %Actor{kind: :ci, interactive: false, detected_by: ["env:CI"]},
      vf_version: "0.5.0",
      data: {kind, payload}
    }
  end
end
