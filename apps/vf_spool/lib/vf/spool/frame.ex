defmodule Vf.Spool.Frame do
  @moduledoc """
  The batch frame of the spool (ADR-E03). A frame is two lines: the run's events as one JSON array,
  then a commit marker `{"frame": count, "sha256": hex}` whose checksum covers the array line.

  A reader accepts a frame only when both lines are present and the count and checksum match. The
  first frame that does not match ends the read, so a torn tail is dropped and nothing after a bad
  frame is trusted. A line that checks out but is not a valid envelope is `{:error, {:malformed,
  reason}}`, because a checksum that matches means the bytes were written deliberately.
  """

  alias Vf.Schema.Envelope

  @doc "The frame text for `events`: the array line, the marker line, and a newline after each."
  @spec encode([Envelope.t()]) :: String.t()
  def encode(events) do
    events_line = "[" <> Enum.map_join(events, ",", &Envelope.to_json/1) <> "]"
    marker = JSON.encode!(%{"frame" => length(events), "sha256" => sha256(events_line)})

    events_line <> "\n" <> marker <> "\n"
  end

  @doc "The events of every complete frame in `text`, in order. A torn tail is dropped."
  @spec decode(String.t()) :: {:ok, [Envelope.t()]} | {:error, {:malformed, term()}}
  def decode(text) do
    text
    |> String.split("\n", trim: true)
    |> complete_frames([])
    |> envelopes()
  end

  defp complete_frames([events_line, marker_line | rest], acc) do
    if checked?(events_line, marker_line) do
      complete_frames(rest, [events_line | acc])
    else
      Enum.reverse(acc)
    end
  end

  defp complete_frames(_torn, acc), do: Enum.reverse(acc)

  defp checked?(events_line, marker_line) do
    with {:ok, %{"frame" => count, "sha256" => sum}} <- JSON.decode(marker_line),
         {:ok, events} when is_list(events) <- JSON.decode(events_line) do
      count == length(events) and sum == sha256(events_line)
    else
      _other -> false
    end
  end

  # Frames are decoded in order. Each frame's events are collected in reverse and flattened once, so
  # a spool of many frames is read in linear time.
  defp envelopes(events_lines) do
    Enum.reduce_while(events_lines, {:ok, []}, fn events_line, {:ok, acc} ->
      case decode_events(events_line) do
        {:ok, events} -> {:cont, {:ok, [events | acc]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, frames} -> {:ok, frames |> Enum.reverse() |> Enum.concat()}
      error -> error
    end
  end

  defp decode_events(events_line) do
    {:ok, objects} = JSON.decode(events_line)

    objects
    |> Enum.reduce_while({:ok, []}, fn object, {:ok, acc} ->
      case Envelope.from_json(JSON.encode!(object)) do
        {:ok, envelope} -> {:cont, {:ok, [envelope | acc]}}
        {:error, reason} -> {:halt, {:error, {:malformed, reason}}}
      end
    end)
    |> case do
      {:ok, reversed} -> {:ok, Enum.reverse(reversed)}
      error -> error
    end
  end

  defp sha256(text), do: :sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower)
end
