defmodule Vf.TestMock.FakeTransporter do
  @moduledoc """
  A transporter for tests (vf_interface §10). The term it takes says how it answers, so
  each test chooses its own behaviour and no process is started.

  Build a transporter term with `new/1`. Its `:respond` option is one of:

    * `:accept` (the default): every item gets `accepted`.
    * `{:retry, retry_after_ms}`: every item gets `retry`.
    * `{:unavailable, retry_after_ms}`: the whole batch is refused as unavailable.
    * `:timeout`: the whole batch times out.

  The `:reject` option lists item ids that get `rejected` instead of the answer above.
  `send/2` refuses a batch of more than 25 items (T-I3), because the batch is the caller's
  to split.
  """

  @behaviour Vf.Transport

  alias Vf.Transport.Ack

  @max_batch 25

  @type respond ::
          :accept
          | {:retry, non_neg_integer()}
          | {:unavailable, non_neg_integer() | nil}
          | :timeout

  @type t :: %{name: String.t(), respond: respond(), reject: [String.t()]}

  @doc "Returns a transporter term. `:name` defaults to `\"fake\"`."
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    %{
      name: Keyword.get(opts, :name, "fake"),
      respond: Keyword.get(opts, :respond, :accept),
      reject: Keyword.get(opts, :reject, [])
    }
  end

  @doc "Returns the transporter's name."
  @impl true
  def name(%{name: name}), do: name

  @doc "Answers a batch of at most 25 items as the transporter's `:respond` option says."
  @impl true
  def send(_transporter, items) when length(items) > @max_batch do
    {:error, {:failed, "a batch of #{length(items)} items is more than #{@max_batch}"}}
  end

  def send(%{respond: {:unavailable, retry_after}}, _items),
    do: {:error, {:unavailable, retry_after}}

  def send(%{respond: :timeout}, _items), do: {:error, :timeout}

  def send(%{respond: respond, reject: reject}, items) do
    {:ok, Enum.map(items, &ack(&1, respond, reject))}
  end

  defp ack(%{"id" => id}, respond, reject) do
    if id in reject,
      do: %Ack{id: id, status: :rejected, reason: "rejected by the fake"},
      else: answer(id, respond)
  end

  defp answer(id, :accept), do: %Ack{id: id, status: :accepted}
  defp answer(id, {:retry, retry_after}), do: %Ack{id: id, status: :retry, reason: "retry after #{retry_after} ms"}
end
