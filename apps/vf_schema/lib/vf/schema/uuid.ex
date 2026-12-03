defmodule Vf.Schema.UUID do
  @moduledoc """
  UUIDv7 text for event ids and branch instance ids (ADR-E02, RFC 9562).

  The first 48 bits are the Unix time in milliseconds, so ids sort by creation time to the
  millisecond. Ids made in the same millisecond are ordered at random. The ids are idempotency
  keys, so that order is enough. The rest is random, from `:crypto.strong_rand_bytes/1`.
  The text is canonical: lowercase, hyphenated, 36 characters.
  """

  @doc """
  A fresh UUIDv7 as lowercase hyphenated text.

      iex> Vf.Schema.UUID.v7() |> String.length()
      36
  """
  @spec v7() :: String.t()
  def v7 do
    unix_ms = System.system_time(:millisecond)
    <<rand_a::12, rand_b::62, _::6>> = :crypto.strong_rand_bytes(10)

    # 48 bits of time, the version 7, 12 random bits, the RFC variant 0b10, 62 random bits.
    bits = <<unix_ms::48, 7::4, rand_a::12, 2::2, rand_b::62>>

    <<a::binary-size(8), b::binary-size(4), c::binary-size(4), d::binary-size(4),
      e::binary-size(12)>> = Base.encode16(bits, case: :lower)

    Enum.join([a, b, c, d, e], "-")
  end
end
