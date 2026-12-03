defmodule Vf.Pipeline.Sanitise do
  @moduledoc """
  Makes an argument list safe to record (C06 PL-6 to PL-8, I5).

    * The value that follows a secret flag is replaced, and the flag is kept. The flags are `-m`,
      `--message`, `-F`, `--file`, `--author`, `-c`, `--config-env` and `--data` (the JSON object of
      `vf debug event`, which the `debug` event holds). The `--flag=value` form is handled the same way.
    * URL userinfo is stripped, so `https://user:secret@host/repo` becomes `https://host/repo`.
    * When `send_file_paths` is `"none"`, every argument that holds a `/` becomes `<path>`, so no path
      reaches the recorded data. Any other value keeps the paths.

  A redacted value never appears in the result (I5).
  """

  @secret_flags ~w(-m --message -F --file --author -c --config-env --data)
  @redacted "<redacted>"
  @path "<path>"

  @doc "Returns `argv` with the secrets redacted, the userinfo stripped, and the paths kept or replaced."
  @spec sanitise([String.t()], String.t()) :: [String.t()]
  def sanitise(argv, send_file_paths) do
    argv
    |> redact_values([])
    |> Enum.map(&strip_userinfo/1)
    |> paths(send_file_paths)
  end

  defp redact_values([], acc), do: Enum.reverse(acc)

  defp redact_values([flag, _value | rest], acc) when flag in @secret_flags do
    redact_values(rest, [@redacted, flag | acc])
  end

  defp redact_values([arg | rest], acc) do
    case String.split(arg, "=", parts: 2) do
      [flag, _value] when flag in @secret_flags ->
        redact_values(rest, ["#{flag}=#{@redacted}" | acc])

      _other ->
        redact_values(rest, [arg | acc])
    end
  end

  defp strip_userinfo(arg) do
    Regex.replace(~r{([A-Za-z][A-Za-z0-9+.\-]*://)[^/@\s]*@}, arg, "\\1")
  end

  defp paths(argv, "none"), do: Enum.map(argv, &path_arg/1)
  defp paths(argv, _kept), do: argv

  defp path_arg(arg) do
    if String.contains?(arg, "/"), do: @path, else: arg
  end
end
