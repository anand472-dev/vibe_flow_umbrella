defmodule Vf.Config.Fingerprint do
  @moduledoc """
  The policy fingerprint (design §13). It is `sha256:` and the first 16 lowercase hex
  digits of the SHA-256 of the canonical JSON of the resolved values.

  Canonical JSON sorts the keys, has no whitespace, and writes a float in its shortest
  round-trip form. Sources are not part of the fingerprint (design A10).
  """

  alias Vf.Config.Policy

  @doc "Returns the fingerprint of a resolved policy."
  @spec of(Policy.t()) :: String.t()
  def of(%Policy{values: values}) do
    body =
      values
      |> Enum.sort()
      |> Enum.map_join(",", fn {key, value} -> JSON.encode!(key) <> ":" <> encode(untag(value)) end)

    digest = :crypto.hash(:sha256, "{" <> body <> "}")
    "sha256:" <> binary_part(Base.encode16(digest, case: :lower), 0, 16)
  end

  defp untag(nil), do: nil
  defp untag({_tag, value}), do: value

  defp encode(nil), do: "null"
  defp encode(value) when is_boolean(value), do: Atom.to_string(value)
  defp encode(value) when is_integer(value), do: Integer.to_string(value)
  defp encode(value) when is_float(value), do: Float.to_string(value)
  defp encode(value) when is_binary(value), do: JSON.encode!(value)
  defp encode(value) when is_list(value), do: "[" <> Enum.map_join(value, ",", &encode/1) <> "]"
end
