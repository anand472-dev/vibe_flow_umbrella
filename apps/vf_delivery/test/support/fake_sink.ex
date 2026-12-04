defmodule Vf.Delivery.FakeSink do
  @moduledoc """
  A sink for tests (test only). Each `send/2` reports its batch to the process that runs the flush, as
  `{:fake_batch, key, ids}`, before it answers. The answer is `respond.(call)`, where `call` counts the
  sends to this sink in the test process: `:ok` accepts the batch, an `{:error, _}` refuses it, and a
  function that raises makes the send crash after the sink has written.
  """

  @behaviour Vf.Delivery.Sink

  defstruct key: "acme.fake", respond: &__MODULE__.accept/1

  @type t :: %__MODULE__{key: String.t(), respond: (pos_integer() -> :ok | {:error, term()})}

  @doc "The default answer: every batch is accepted."
  @spec accept(pos_integer()) :: :ok
  def accept(_call), do: :ok

  @impl true
  def kind(_sink), do: "fake"

  @impl true
  def key(%__MODULE__{key: key}), do: key

  @impl true
  def send(%__MODULE__{key: key, respond: respond}, batch) do
    call = Process.get({__MODULE__, key}, 0) + 1
    Process.put({__MODULE__, key}, call)
    Kernel.send(self(), {:fake_batch, key, Enum.map(batch, & &1.id)})
    respond.(call)
  end
end
