defmodule Vf.Schema do
  @moduledoc """
  The wire contract shared by `vf` and the delivery daemon: the origin, id and hash rules
  here, the event envelope v1 (`Vf.Schema.Envelope`), the payloads (`Vf.Schema.Kinds`), the
  actor (`Vf.Schema.Actor`), UUIDv7 ids (`Vf.Schema.UUID`) and the spool schema
  (`Vf.Schema.Spool`).

  It does no git I/O and reads no policy. Its only file access is in `Vf.Schema.Spool`.

  ## Hashed ids (ADR-E04)

    * `repo_id/2` is `"r:"` plus the first 16 lowercase hex digits of SHA-256 over the root
      commit, a NUL byte and the normalised origin.
    * `human_id/2` is `"user:"` plus the first 16 hex digits of SHA-256 over the salt and the
      trimmed, lowercased email. The email never appears in the output (I6).
    * `MachineId` is `"sha256:"` plus 16 hex digits of SHA-256 over the salt and the hostname
      (I7), computed by `machine_id/2`.

  ## Origin normalisation (I5)

  `normalise_origin/1` drops the scheme and the userinfo, lowercases the host, turns the scp
  form `host:owner/repo` into `host/owner/repo`, and strips trailing `/` and `.git`. A numeric
  port is kept, so `ssh://host:2222/o/r` gives `host:2222/o/r`. Applying the function to its
  own output changes nothing.
  """

  @schema_version 1

  @typedoc """
  An event kind, as the envelope's `kind` names it. `{:unknown, name}` is a kind this build
  does not know: it is read and written back with its name and payload unchanged.
  """
  @type kind ::
          :command
          | :debug
          | :flow
          | :commit
          | :gate
          | :test_run
          | :reconcile
          | :trace
          | :waka
          | {:unknown, String.t()}

  @typedoc "A kind's payload, tagged by kind. The struct is one of `Vf.Schema.Kinds.*`."
  @type data :: {kind(), struct() | map()}

  @doc "The envelope version this build writes (`v`)."
  @spec schema_version() :: 1
  def schema_version, do: @schema_version

  @doc """
  Normalises a git remote URL so that every spelling of one remote gives one value.

      iex> Vf.Schema.normalise_origin("git@github.com:o/r.git")
      "github.com/o/r"

      iex> Vf.Schema.normalise_origin("https://user:token@GitHub.com/o/r.git/")
      "github.com/o/r"

      iex> Vf.Schema.normalise_origin("ssh://host:2222/o/r")
      "host:2222/o/r"
  """
  @spec normalise_origin(String.t()) :: String.t()
  def normalise_origin(origin) when is_binary(origin) do
    {scheme?, rest} = split_scheme(String.trim(origin))
    {authority, path} = split_path(rest)

    host_port = authority |> String.split("@") |> List.last() |> String.trim()

    {host, tail} =
      case String.split(host_port, ":", parts: 2) do
        [host] -> {host, nil}
        [host, tail] -> {host, tail}
      end

    {head, tail_path} = head_and_rest(host, tail, path, scheme?)
    strip_suffixes(render(head, tail_path))
  end

  @doc """
  The repository id `"r:<16 hex>"` for a root commit and an optional origin URL. The origin is
  normalised first, so two spellings of one remote give one id. A missing origin hashes as
  the empty string.

      iex> Vf.Schema.repo_id("abc", "git@github.com:o/r.git") == Vf.Schema.repo_id("abc", "https://github.com/o/r")
      true
  """
  @spec repo_id(String.t(), String.t() | nil) :: String.t()
  def repo_id(root_commit, origin) when is_binary(root_commit) do
    "r:" <> hex16([root_commit, <<0>>, origin_part(origin)])
  end

  @doc """
  The human id `"user:<16 hex>"` for an email, salted with `salt` (the `privacy.identity`
  salt, C03). The email is trimmed and lowercased first. The raw email is never in the output.

      iex> String.starts_with?(Vf.Schema.human_id("salt", "Dev@Example.com"), "user:")
      true
  """
  @spec human_id(String.t(), binary()) :: String.t()
  def human_id(salt, email) when is_binary(salt) and is_binary(email) do
    "user:" <> hex16([salt, email |> String.trim() |> String.downcase()])
  end

  @doc """
  The MachineId `"sha256:"` plus 16 hex digits of SHA-256 over the salt and the hostname (I7).
  The hostname never appears in the result.

      iex> String.starts_with?(Vf.Schema.machine_id("salt", "laptop.local"), "sha256:")
      true
  """
  @spec machine_id(String.t(), String.t()) :: String.t()
  def machine_id(salt, hostname) when is_binary(salt) and is_binary(hostname) do
    "sha256:" <> hex16([salt, hostname])
  end

  defp origin_part(nil), do: ""
  defp origin_part(origin), do: normalise_origin(origin)

  defp hex16(data) do
    :sha256 |> :crypto.hash(data) |> Base.encode16(case: :lower) |> binary_part(0, 16)
  end

  # `scheme://` counts only when no `/` comes before it, so that a path such as `a/b://c`
  # is left alone and the function stays idempotent.
  defp split_scheme(url) do
    case String.split(url, "://", parts: 2) do
      [scheme, rest] -> if String.contains?(scheme, "/"), do: {false, url}, else: {true, rest}
      [_] -> {false, url}
    end
  end

  # The path keeps its leading "/" so that the scp form can glue its first segment back on.
  defp split_path(rest) do
    case String.split(rest, "/", parts: 2) do
      [authority] -> {authority, ""}
      [authority, path] -> {authority, "/" <> path}
    end
  end

  # A numeric port is kept. Otherwise a colon in an scp-style origin (no scheme) starts the
  # path, and a colon in a URL is dropped with what follows it.
  defp head_and_rest(host, tail, path, scheme?) do
    cond do
      tail != nil and digits?(tail) -> {host <> ":" <> tail, path}
      tail != nil and not scheme? -> {host, tail <> path}
      true -> {host, path}
    end
  end

  defp digits?(text), do: String.match?(text, ~r/\A[0-9]+\z/)

  # The head is trimmed here as well as before the colon split. The scp split can leave
  # whitespace at its end, and a second pass would otherwise trim it away.
  defp render(head, rest) do
    head = head |> String.trim() |> String.downcase()

    case String.trim_leading(rest, "/") do
      "" -> head
      rest -> head <> "/" <> rest
    end
  end

  defp strip_suffixes(value) do
    stripped = value |> String.trim_trailing() |> String.trim_trailing("/") |> strip_git()
    if stripped == value, do: value, else: strip_suffixes(stripped)
  end

  defp strip_git(value) do
    if String.ends_with?(value, ".git"),
      do: binary_part(value, 0, byte_size(value) - 4),
      else: value
  end
end
