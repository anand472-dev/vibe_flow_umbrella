defmodule Vf.Changelog.Entry do
  @moduledoc """
  One changelog entry: the summary of a change, its bump, its topic and the number
  of its pull request.

  Design decision (decided 2026-12-03): each change records its own bump, which is
  `:major`, `:minor` or `:patch`. A change that records none takes the default bump
  of its topic: `feature` is `:minor`, and `bugfix`, `doc`, `test`, `ci`,
  `refactor`, `chore` and `nfr` are `:patch`. A release takes the highest bump among
  its changes, once, and applies it to the previous version. The bumps do not add up.

  Build an entry with `new/1`, which validates every field.
  """

  @default_bumps %{
    feature: :minor,
    bugfix: :patch,
    doc: :patch,
    test: :patch,
    ci: :patch,
    refactor: :patch,
    chore: :patch,
    nfr: :patch
  }
  @topics Map.keys(@default_bumps)
  @bumps [:major, :minor, :patch]

  defstruct [:summary, :bump, :topic, :pr]

  @type bump :: :major | :minor | :patch
  @type topic :: :feature | :bugfix | :doc | :test | :ci | :refactor | :chore | :nfr

  @type t :: %__MODULE__{
          summary: String.t(),
          bump: bump() | nil,
          topic: topic(),
          pr: pos_integer()
        }

  @type reason ::
          :invalid_summary
          | :empty_summary
          | :multiline_summary
          | :invalid_bump
          | :invalid_topic
          | :invalid_pr

  @doc """
  Validates the attributes of an entry and returns the entry.

  The attributes are a map with `:summary`, `:topic` and `:pr`, and an optional
  `:bump`, which is `nil` when none is recorded. The summary is trimmed. The reasons
  are:

    * `:invalid_summary`: the summary is not a string
    * `:empty_summary`: the summary is blank
    * `:multiline_summary`: the summary spans more than one line
    * `:invalid_bump`: the bump is not `:major`, `:minor`, `:patch` or `nil`
    * `:invalid_topic`: the topic is not one of the eight topics
    * `:invalid_pr`: the PR number is not a positive integer
  """
  @spec new(map()) :: {:ok, t()} | {:error, reason()}
  def new(attrs) when is_map(attrs) do
    with {:ok, summary} <- validate_summary(Map.get(attrs, :summary)),
         {:ok, bump} <- validate_bump(Map.get(attrs, :bump)),
         {:ok, topic} <- validate_topic(Map.get(attrs, :topic)),
         {:ok, pr} <- validate_pr(Map.get(attrs, :pr)) do
      {:ok, %__MODULE__{summary: summary, bump: bump, topic: topic, pr: pr}}
    end
  end

  @doc """
  Returns the default bump of a topic.
  """
  @spec default_bump(topic()) :: bump()
  def default_bump(topic), do: Map.fetch!(@default_bumps, topic)

  @doc """
  Returns the bump or the topic named `name`, as its atom. Any other name is returned as it is,
  so `new/1` refuses it. No atom is made from the name, because the names come from a file.
  """
  @spec lookup(String.t()) :: atom() | String.t()
  def lookup(name), do: Enum.find(@bumps ++ @topics, name, &(Atom.to_string(&1) == name))

  defp validate_summary(summary) when is_binary(summary) do
    trimmed = String.trim(summary)

    cond do
      trimmed == "" -> {:error, :empty_summary}
      String.contains?(trimmed, ["\n", "\r"]) -> {:error, :multiline_summary}
      true -> {:ok, trimmed}
    end
  end

  defp validate_summary(_summary), do: {:error, :invalid_summary}

  defp validate_bump(nil), do: {:ok, nil}
  defp validate_bump(bump) when bump in @bumps, do: {:ok, bump}
  defp validate_bump(_bump), do: {:error, :invalid_bump}

  defp validate_topic(topic) when topic in @topics, do: {:ok, topic}
  defp validate_topic(_topic), do: {:error, :invalid_topic}

  defp validate_pr(pr) when is_integer(pr) and pr > 0, do: {:ok, pr}
  defp validate_pr(_pr), do: {:error, :invalid_pr}
end
