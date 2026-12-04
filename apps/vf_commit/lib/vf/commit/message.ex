defmodule Vf.Commit.Message do
  @moduledoc """
  The agent's share of a commit message (C19, step 3): the adapter for a configured name, the run of
  that adapter on the staged diff, the parse of its output, the validation of the text, and the words
  that name each failure. The adapters this build has are `claude`, `codex` and `agy`, which are stubs
  that refuse, so a real run is never reached here. The action asks for consent and for review; this
  module only drafts.

  The policy keys are read here: the subject limit, the style, the co-author flag and the timeout. The
  timeout is `commit.message.timeout_secs`, and it replaces the one the adapter's command spec gives.
  """

  alias Vf.Commit.Agent
  alias Vf.Commit.Agent.{Agy, Claude, Codex, CommandSpec, Prompt}
  alias Vf.Commit.Diff
  alias Vf.Config
  alias Vf.Config.Policy

  @body_wrap 72

  @doc "Returns the adapter module of a configured agent name, or `:error` when it has none in this build."
  @spec adapter(String.t()) :: {:ok, module()} | :error
  def adapter("claude"), do: {:ok, Claude}
  def adapter("codex"), do: {:ok, Codex}
  def adapter("agy"), do: {:ok, Agy}
  def adapter(_name), do: :error

  @doc """
  Drafts the commit message of `diff` with the adapter `module`, through the runner `runner`, which is
  `{module, state}`. It builds the prompt, runs the command, parses the output and validates the text.
  A failure of any step is `{:error, {:refused, words}}`, and nothing is committed on it.
  """
  @spec draft(module(), {module(), term()}, Policy.t(), Diff.t()) ::
          {:ok, String.t()} | {:error, {:refused, String.t()}}
  def draft(module, runner, policy, %Diff{} = diff) do
    settings = settings(policy)

    prompt = %Prompt{
      subject_max: settings.subject_max,
      body_wrap: @body_wrap,
      style: settings.style,
      files: diff.files,
      diff: diff.diff
    }

    with {:ok, text} <- attempt(module, runner, prompt, settings.timeout_ms),
         {:ok, message} <-
           Agent.validate(text, settings.subject_max,
             style: settings.style,
             allow_coauthor: settings.allow_coauthor
           ) do
      {:ok, message}
    else
      {:error, error} -> {:error, {:refused, describe(module.name(), error)}}
    end
  end

  @doc "The question that asks consent to send the staged diff to the agent `name`."
  @spec consent_question(String.t(), Diff.t()) :: String.t()
  def consent_question(name, %Diff{} = diff) do
    count = length(diff.files)
    noun = if count == 1, do: "file", else: "files"

    "Send the staged diff (#{count} #{noun}, #{byte_size(diff.diff)} bytes) " <>
      "to the #{name} agent to write the commit message?"
  end

  @doc "The question that asks the person to confirm an agent's message before it is committed."
  @spec review_question(String.t()) :: String.t()
  def review_question(message), do: "Commit this message?\n\n#{message}\n"

  @doc "Names an agent failure in words, for a refusal. The text is never truncated."
  @spec describe(String.t(), Agent.agent_error()) :: String.t()
  def describe(name, :empty), do: "agent #{name} wrote an empty message"

  def describe(name, {:too_long, limit}),
    do:
      "agent #{name} wrote a subject longer than #{limit} characters; the message is not truncated"

  def describe(name, {:malformed, detail}),
    do: "agent #{name} wrote a malformed message: #{detail}"

  def describe(name, {:exit, code, stderr}),
    do: "agent #{name} exited with #{code}" <> tail(stderr)

  def describe(name, {:not_found, binary}),
    do: "agent #{name} is not installed: #{binary} was not found"

  def describe(name, {:timeout, ms}), do: "agent #{name} timed out after #{ms} ms"
  def describe(name, {:io, detail}), do: "agent #{name} could not run: #{detail}"
  def describe(name, {:not_available, message}), do: "agent #{name}: #{message}"
  def describe(name, {:unknown, text}), do: "agent #{name} is unknown: #{text}"

  defp attempt(module, {runner, state}, prompt, timeout_ms) do
    case module.build(prompt) do
      {:error, _reason} = error ->
        error

      %CommandSpec{} = spec ->
        spec = %{spec | timeout: timeout_ms}

        with {:ok, raw} <- runner.run(state, spec, module.needs_pty()), do: module.parse(raw)
    end
  end

  defp tail(stderr) do
    case String.trim(stderr) do
      "" -> ""
      text -> ": " <> text
    end
  end

  defp settings(policy) do
    %{
      subject_max: int(policy, "commit.message.subject_max", 72),
      style: style(policy),
      allow_coauthor: Config.value(policy, "commit.message.allow_coauthor") == {:bool, true},
      timeout_ms: 1_000 * int(policy, "commit.message.timeout_secs", 60)
    }
  end

  defp style(policy) do
    case Config.value(policy, "commit.message.style") do
      {:str, "conventional"} -> :conventional
      _plain -> :plain
    end
  end

  defp int(policy, key, default) do
    case Config.value(policy, key) do
      {:int, value} -> value
      nil -> default
    end
  end
end
