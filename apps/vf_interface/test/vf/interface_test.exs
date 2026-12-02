defmodule Vf.InterfaceTest do
  use ExUnit.Case, async: true

  # Each behaviour declares exactly the callbacks listed here.
  @expected %{
    Vf.Git.Backend => [
      status: 1,
      root: 1,
      head: 1,
      ref_tip: 2,
      config_list: 2,
      show_file: 3,
      ref_tx: 1,
      notes_read: 3,
      notes_list: 2,
      patch_id: 2,
      notes_add: 4
    ],
    Vf.Forge => [
      flavour: 1,
      repo: 1,
      release_exists: 2,
      create_release: 3,
      upload_asset: 4,
      protected_branches: 1,
      notes_fetch_refspec: 1,
      capabilities: 1
    ],
    Vf.Commit.Agent => [name: 0, binary: 0, min_version: 0, build: 1, parse: 1, needs_pty: 0],
    Vf.Delivery.Sink => [kind: 1, key: 1, send: 2],
    Vf.Pipeline.Action => [name: 0, needs: 0, mutation: 0, preflight: 1, act: 1],
    Vf.Transport => [name: 1, send: 2]
  }

  test "each behaviour declares the expected callbacks" do
    for {module, callbacks} <- @expected do
      assert Enum.sort(module.behaviour_info(:callbacks)) == Enum.sort(callbacks),
             "callbacks differ for #{inspect(module)}"
    end
  end

  test "Vf.Forge.protected_branches/1 is the only optional callback" do
    assert Vf.Forge.behaviour_info(:optional_callbacks) == [protected_branches: 1]
  end

  test "Vf.Transport.Ack carries id, status and reason" do
    ack = %Vf.Transport.Ack{id: "b1", status: :accepted, reason: nil}
    assert {ack.id, ack.status, ack.reason} == {"b1", :accepted, nil}
  end
end
