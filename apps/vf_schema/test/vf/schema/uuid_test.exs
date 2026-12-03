defmodule Vf.Schema.UUIDTest do
  use ExUnit.Case, async: true

  alias Vf.Schema.UUID

  doctest Vf.Schema.UUID

  @v7 ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/

  test "v7 is canonical lowercase text, version 7, with the RFC variant" do
    assert UUID.v7() =~ @v7
  end

  test "the leading 48 bits are the Unix time in milliseconds" do
    before = System.system_time(:millisecond)
    id = UUID.v7()
    after_ms = System.system_time(:millisecond)

    <<ms::48, _rest::binary>> = id |> String.replace("-", "") |> Base.decode16!(case: :lower)

    assert ms >= before and ms <= after_ms
  end

  test "ids made later sort later" do
    ids =
      for _ <- 1..5 do
        Process.sleep(2)
        UUID.v7()
      end

    assert ids == Enum.sort(ids)
  end

  test "ids are unique" do
    ids = for _ <- 1..1000, do: UUID.v7()
    assert length(Enum.uniq(ids)) == 1000
  end
end
