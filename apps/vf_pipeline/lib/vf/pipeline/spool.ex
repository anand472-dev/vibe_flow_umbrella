defmodule Vf.Pipeline.Spool do
  @moduledoc """
  Behaviour for the spool that a run records to (C04, ADR-E03).

  `write_batch/2` writes one batch frame, with one `fsync`, and returns `:ok` only once the frame is
  durable (NFR-E8). The handle is whatever the implementation needs to reach its open spool. The
  real spool is `vf_spool`, and the tests use an in-memory one.
  """

  alias Vf.Schema.Envelope

  @callback write_batch(handle :: term(), batch :: [Envelope.t()]) :: :ok | {:error, term()}
end
