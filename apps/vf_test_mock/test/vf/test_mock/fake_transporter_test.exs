defmodule Vf.TestMock.FakeTransporterTest do
  use ExUnit.Case, async: true

  alias Vf.TestMock.FakeTransporter
  alias Vf.Transport.Ack

  defp items(count), do: for(n <- 1..count, do: %{"id" => "item-#{n}"})

  test "the fake implements the transporter behaviour" do
    {:module, FakeTransporter} = Code.ensure_loaded(FakeTransporter)

    for {name, arity} <- Vf.Transport.behaviour_info(:callbacks) do
      assert function_exported?(FakeTransporter, name, arity), "#{name}/#{arity}"
    end
  end

  test "the name is the one given, and \"fake\" by default" do
    assert FakeTransporter.name(FakeTransporter.new()) == "fake"
    assert FakeTransporter.name(FakeTransporter.new(name: "waka")) == "waka"
  end

  test "by default every item is accepted, in order" do
    transporter = FakeTransporter.new()

    assert {:ok, [%Ack{id: "item-1", status: :accepted}, %Ack{id: "item-2", status: :accepted}]} =
             FakeTransporter.send(transporter, items(2))
  end

  test "a retry answer keeps every item pending, with its backoff in the reason" do
    transporter = FakeTransporter.new(respond: {:retry, 500})

    assert {:ok, [%Ack{status: :retry, reason: "retry after 500 ms"}]} =
             FakeTransporter.send(transporter, items(1))
  end

  test "listed ids are rejected, and the others get the normal answer" do
    transporter = FakeTransporter.new(reject: ["item-2"])

    assert {:ok, [%Ack{id: "item-1", status: :accepted}, %Ack{id: "item-2", status: :rejected, reason: reason}]} =
             FakeTransporter.send(transporter, items(2))

    assert reason == "rejected by the fake"
  end

  test "an unavailable transporter refuses the whole batch with its retry delay" do
    transporter = FakeTransporter.new(respond: {:unavailable, 2_000})

    assert {:error, {:unavailable, 2_000}} = FakeTransporter.send(transporter, items(3))
  end

  test "a timeout fails the whole batch" do
    transporter = FakeTransporter.new(respond: :timeout)

    assert {:error, :timeout} = FakeTransporter.send(transporter, items(1))
  end

  test "a batch of 25 is accepted and a batch of 26 is refused (T-I3)" do
    transporter = FakeTransporter.new()

    assert {:ok, acks} = FakeTransporter.send(transporter, items(25))
    assert length(acks) == 25

    assert {:error, {:failed, "a batch of 26 items is more than 25"}} =
             FakeTransporter.send(transporter, items(26))
  end
end
