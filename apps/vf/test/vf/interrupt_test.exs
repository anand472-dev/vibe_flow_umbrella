defmodule Vf.InterruptTest do
  use ExUnit.Case, async: true

  alias Vf.Interrupt

  setup do
    test_pid = self()
    name = :"interrupt_#{Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false)}"
    halt = fn status -> send(test_pid, {:halt, status}) end
    start_supervised!({Interrupt, name: name, halt: halt})

    %{server: name}
  end

  test "no interrupt has been recorded at first", %{server: server} do
    refute Interrupt.interrupted?(server)
  end

  test "the first interrupt sets the flag and does not halt", %{server: server} do
    assert Interrupt.interrupt(server) == :interrupted
    assert Interrupt.interrupted?(server)
    refute_received {:halt, _status}
  end

  test "count gives the number of interrupts recorded", %{server: server} do
    assert Interrupt.count(server) == 0
    Interrupt.interrupt(server)
    assert Interrupt.count(server) == 1
    Interrupt.interrupt(server)
    assert Interrupt.count(server) == 2
  end

  test "the second interrupt halts with status 130", %{server: server} do
    assert Interrupt.interrupt(server) == :interrupted
    assert Interrupt.interrupt(server) == :halted
    assert_received {:halt, 130}
  end

  test "a registered cleanup runs before the halt on the second interrupt", %{server: server} do
    test = self()
    Interrupt.register_cleanup(server, fn -> send(test, :cleanup) end)

    assert Interrupt.interrupt(server) == :interrupted
    refute_received :cleanup

    assert Interrupt.interrupt(server) == :halted
    assert {:messages, [:cleanup, {:halt, 130}]} = Process.info(self(), :messages)
  end

  test "a cleanup registered and never run on a first interrupt does not run", %{server: server} do
    test = self()
    Interrupt.register_cleanup(server, fn -> send(test, :cleanup) end)

    assert Interrupt.interrupt(server) == :interrupted
    refute_received :cleanup
    refute_received {:halt, _status}
  end

  test "a cleanup that is unregistered does not run on the second interrupt", %{server: server} do
    test = self()
    ref = Interrupt.register_cleanup(server, fn -> send(test, :cleanup) end)

    assert Interrupt.unregister_cleanup(server, ref)
    refute Interrupt.unregister_cleanup(server, ref)

    Interrupt.interrupt(server)
    assert Interrupt.interrupt(server) == :halted
    refute_received :cleanup
    assert_received {:halt, 130}
  end
end
