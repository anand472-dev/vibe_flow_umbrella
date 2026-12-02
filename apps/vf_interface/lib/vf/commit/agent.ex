defmodule Vf.Commit.Agent do
  @moduledoc """
  Behaviour for a commit-message agent (vf_interface §7). An agent proposes one commit
  message and never changes the repository.

  `build/1` and `parse/1` are pure (A-I1). The process that runs the agent belongs to the
  commit app, not to this behaviour (§7.1). `validate/2` and `validate/3` are pure module functions of this module, not callbacks
  (vf_interface §16). `known_agents/0` is not here: policy owns that list (§11.1).

  Known names: `claude`, `codex`, `agy`, `copilot` and `cursor`. In this build `claude`,
  `codex` and `agy` are stubs that exit 2, and `copilot` and `cursor` have no adapter.
  """

  @type message_style :: :conventional | :plain
  @type file_status :: :added | :modified | :deleted | :renamed
  @typedoc "The options of validate/3: the subject style and whether a co-author trailer is allowed."
  @type validate_opts :: [style: message_style(), allow_coauthor: boolean()]

  @type agent_error ::
          {:unknown, String.t()}
          | :empty
          | {:malformed, String.t()}
          | {:too_long, limit :: pos_integer()}
          | {:exit, code :: integer(), stderr_tail :: String.t()}
          | {:not_found, binary :: String.t()}
          | {:timeout, after_ms :: non_neg_integer()}
          | {:io, String.t()}
          | {:not_available, message :: String.t()}

  @callback name() :: String.t()
  @callback binary() :: String.t()
  @callback min_version() :: String.t() | nil
  @callback build(prompt :: Vf.Commit.Agent.Prompt.t()) ::
              Vf.Commit.Agent.CommandSpec.t() | {:error, agent_error()}
  @callback parse(raw :: Vf.Commit.Agent.RawOutput.t()) ::
              {:ok, String.t()} | {:error, agent_error()}
  @callback needs_pty() :: boolean()

  @doc """
  Validates an agent's message with the defaults: plain style, and no co-author trailer
  (§7.4). See `validate/3`.
  """
  @spec validate(String.t(), pos_integer()) :: {:ok, String.t()} | {:error, agent_error()}
  def validate(message, subject_max), do: validate(message, subject_max, [])

  @doc """
  Checks an agent's message against the rules of §7.4, in order: strip blank lines and a
  wrapping fence, reject an empty message, reject a subject longer than `subject_max`
  (counted in graphemes), reject a `Co-Authored-By:` trailer unless `allow_coauthor` is
  set, and, for the conventional style, require `type(scope)!: description` in the subject.
  The message is never truncated or rewritten, except for the fences and blank lines it
  strips (A-I2). Line endings are kept.
  """
  @spec validate(String.t(), pos_integer(), validate_opts()) ::
          {:ok, String.t()} | {:error, agent_error()}
  def validate(message, subject_max, opts)
      when is_binary(message) and is_integer(subject_max) and subject_max > 0 do
    style = Keyword.get(opts, :style, :plain)
    allow_coauthor = Keyword.get(opts, :allow_coauthor, false)
    text = strip(message)

    with {:ok, text} <- non_empty(text),
         :ok <- subject_length(text, subject_max),
         :ok <- coauthor(text, allow_coauthor),
         :ok <- conventional(text, style) do
      {:ok, text}
    end
  end

  # Only a fence that wraps the whole message is removed (D-agent-fence).
  defp strip(message) do
    message
    |> String.split("\n")
    |> trim_blank()
    |> unfence()
    |> trim_blank()
    |> Enum.join("\n")
    |> String.trim_trailing("\r")
  end

  defp unfence([first | [_ | _] = rest] = lines) do
    if fence_open?(first) and fence_close?(List.last(rest)) do
      Enum.drop(rest, -1)
    else
      lines
    end
  end

  defp unfence(lines), do: lines

  defp trim_blank(lines) do
    lines
    |> Enum.drop_while(&blank?/1)
    |> Enum.reverse()
    |> Enum.drop_while(&blank?/1)
    |> Enum.reverse()
  end

  defp blank?(line), do: String.trim(line) == ""
  defp fence_open?(line), do: String.starts_with?(String.trim_leading(line), "```")
  defp fence_close?(line), do: String.trim(line) == "```"

  defp non_empty(""), do: {:error, :empty}
  defp non_empty(text), do: {:ok, text}

  defp subject_length(text, subject_max) do
    if String.length(subject(text)) > subject_max,
      do: {:error, {:too_long, subject_max}},
      else: :ok
  end

  defp coauthor(_text, true), do: :ok

  defp coauthor(text, false) do
    if String.contains?(text, "Co-Authored-By:"),
      do: {:error, {:malformed, "message contains a Co-Authored-By: trailer"}},
      else: :ok
  end

  defp conventional(_text, :plain), do: :ok

  defp conventional(text, :conventional) do
    subject = subject(text)

    if Regex.match?(~r/^[a-z]+(\([^)]+\))?!?: .+/, subject),
      do: :ok,
      else: {:error, {:malformed, subject}}
  end

  # The subject is the first line, without the carriage return of a CRLF ending.
  defp subject(text), do: text |> String.split("\n") |> hd() |> String.trim_trailing("\r")
end
