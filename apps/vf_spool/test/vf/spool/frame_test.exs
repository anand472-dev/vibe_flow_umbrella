defmodule Vf.Spool.FrameTest do
  use ExUnit.Case, async: true

  alias Vf.Schema.Envelope
  alias Vf.Spool.Frame

  @fixture Path.expand("../../fixtures/envelope.json", __DIR__)

  # The minimal debug envelope with its data counter set to `n`.
  defp envelope(n) do
    {:ok, envelope} =
      @fixture
      |> File.read!()
      |> JSON.decode!()
      |> put_n(n)
      |> JSON.encode!()
      |> Envelope.from_json()

    envelope
  end

  defp put_n(object, n), do: put_in(object, ["data", "n"], n)

  # The counter of a decoded debug envelope.
  defp n_of(%Envelope{data: {:debug, %{fields: fields}}}), do: fields["n"]

  defp checksum(text), do: :crypto.hash(:sha256, text) |> Base.encode16(case: :lower)

  test "a frame round-trips its events in order" do
    events = [envelope(1), envelope(2), envelope(3)]

    assert {:ok, ^events} = events |> Frame.encode() |> Frame.decode()
  end

  test "several frames read back as one list, in order" do
    text = Frame.encode([envelope(1)]) <> Frame.encode([envelope(2), envelope(3)])

    assert {:ok, [first, second, third]} = Frame.decode(text)
    assert n_of(first) == 1
    assert n_of(second) == 2
    assert n_of(third) == 3
  end

  test "an empty text has no events" do
    assert {:ok, []} = Frame.decode("")
  end

  test "a torn tail is dropped, and the complete frames before it are kept" do
    complete = Frame.encode([envelope(1)])
    torn = Frame.encode([envelope(2)]) |> binary_part(0, 40)

    assert {:ok, [only]} = Frame.decode(complete <> torn)
    assert n_of(only) == 1
  end

  test "a frame whose events line has no marker is dropped" do
    events_line = "[" <> Envelope.to_json(envelope(1)) <> "]"

    assert {:ok, []} = Frame.decode(events_line <> "\n")
  end

  test "a checksum that does not match ends the read, and nothing after it is trusted" do
    good = Frame.encode([envelope(1)])
    [events_line, marker] = String.split(Frame.encode([envelope(2)]), "\n", trim: true)
    tampered = String.replace(events_line, "\"n\":2", "\"n\":9") <> "\n" <> marker <> "\n"

    assert {:ok, [only]} = Frame.decode(good <> tampered <> Frame.encode([envelope(3)]))
    assert n_of(only) == 1
  end

  test "a marker whose count disagrees with the events is not a frame" do
    events_line = "[" <> Envelope.to_json(envelope(1)) <> "]"
    marker = JSON.encode!(%{"frame" => 2, "sha256" => checksum(events_line)})

    assert {:ok, []} = Frame.decode(events_line <> "\n" <> marker <> "\n")
  end

  test "a marker that is not JSON is not a frame" do
    events_line = "[" <> Envelope.to_json(envelope(1)) <> "]"

    assert {:ok, []} = Frame.decode(events_line <> "\nnot json\n")
  end

  test "an events line that is not a JSON array is not a frame" do
    events_line = JSON.encode!(%{"not" => "an array"})
    marker = JSON.encode!(%{"frame" => 1, "sha256" => checksum(events_line)})

    assert {:ok, []} = Frame.decode(events_line <> "\n" <> marker <> "\n")
  end

  test "a checksummed frame whose event is not a valid envelope is malformed" do
    events_line = ~s([{"not":"an envelope"}])
    marker = JSON.encode!(%{"frame" => 1, "sha256" => checksum(events_line)})

    assert {:error, {:malformed, _reason}} = Frame.decode(events_line <> "\n" <> marker <> "\n")
  end
end
