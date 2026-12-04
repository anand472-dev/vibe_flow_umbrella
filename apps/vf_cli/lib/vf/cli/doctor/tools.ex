defmodule Vf.CLI.Doctor.Tools do
  @moduledoc """
  The tool checks of `vf doctor` (design §5.1): git, just, and the commit-message agent. It also
  holds the search for an executable on PATH and the version comparison that the forge checks use.
  """

  alias Vf.Commit.Agent.{Agy, Claude, Codex, Prompt}
  alias Vf.Config
  alias Vf.Config.Loaded
  alias Vf.Exec

  @min_git "2.54"
  @min_just "1.58"
  @agents %{"claude" => Claude, "codex" => Codex, "agy" => Agy}

  @doc "The minimum git version."
  @spec min_git() :: String.t()
  def min_git, do: @min_git

  @doc "The commit-message agents this build knows, by name."
  @spec agents() :: %{String.t() => module()}
  def agents, do: @agents

  @doc "The git check. A git that cannot be read is a FAIL, as an old one is."
  @spec git_check(Path.t()) :: [Vf.CLI.Doctor.check()]
  def git_check(git) do
    [version_check("git", git, ~r/git version (\d+\.\d+(?:\.\d+)?)/, @min_git, older: :fail, unreadable: :fail)]
  end

  @doc """
  The just check. It runs only when a recipe is named or a justfile exists. A missing just is
  `:missing` (exit 127). An unreadable version is a WARN.
  """
  @spec just_checks(Path.t() | nil | :broken, Loaded.t() | :failed | nil, map()) ::
          [Vf.CLI.Doctor.check()]
  def just_checks(_location, nil, _env), do: []

  def just_checks(_location, :failed, _env) do
    [{:warn, "the just check could not run, because the policy did not load"}]
  end

  def just_checks(location, %Loaded{policy: policy}, env) do
    if just_required?(location, policy) do
      case on_path("just", env) do
        nil -> [{:missing, "just is not on PATH; install just #{@min_just} or later"}]
        just -> [version_check("just", just, ~r/just (\d+\.\d+(?:\.\d+)?)/, @min_just, older: :fail, unreadable: :warn)]
      end
    else
      []
    end
  end

  # A recipe is named when a `just.*` key comes from a layer rather than its default.
  defp just_required?(location, policy) do
    named =
      policy
      |> Config.keys_in()
      |> Enum.any?(&(String.starts_with?(&1, "just.") and Config.source_of(policy, &1) != :default))

    named or justfile?(location)
  end

  defp justfile?(location) when is_binary(location) do
    Enum.any?(["justfile", "Justfile"], &File.regular?(Path.join(location, &1)))
  end

  defp justfile?(_location), do: false

  @doc """
  The commit-message agent check. It runs only when `commit.message.agent` is set. An agent
  with no adapter is a WARN. A stub, which refuses `build/1` with not_available, is a WARN too,
  and its PATH is not checked (design §5.1).
  """
  @spec agent_checks(Loaded.t() | :failed | nil, map(), %{String.t() => module()}) ::
          [Vf.CLI.Doctor.check()]
  def agent_checks(nil, _env, _agents), do: []

  def agent_checks(:failed, _env, _agents) do
    [{:warn, "the commit-message agent check could not run, because the policy did not load"}]
  end

  def agent_checks(%Loaded{policy: policy}, env, agents) do
    case Config.value(policy, "commit.message.agent") do
      {:str, name} -> agent_check(name, env, agents)
      nil -> []
    end
  end

  defp agent_check(name, env, agents) do
    case Map.fetch(agents, name) do
      :error -> [{:warn, "commit-message agent #{name} has no adapter in this build; not checked"}]
      {:ok, agent} -> built_agent_check(name, agent, env)
    end
  end

  defp built_agent_check(name, agent, env) do
    prompt = %Prompt{subject_max: 72, body_wrap: 72, style: :plain, files: [], diff: ""}

    case agent.build(prompt) do
      {:error, {:not_available, _message}} ->
        [{:warn, "commit-message agent #{name} is not built in this build; not checked"}]

      _spec ->
        if on_path(agent.binary(), env),
          do: [{:pass, "commit-message agent #{name}"}],
          else: [{:fail, "commit-message agent #{name} is not on PATH; install the #{name} CLI"}]
    end
  end

  @doc """
  Runs `tool --version` and compares the version it prints with `minimum`. `pattern` captures
  the version first. A version below the minimum has the `older` severity, and one that cannot
  be read has the `unreadable` severity.
  """
  @spec version_check(String.t(), Path.t(), Regex.t(), String.t(), keyword()) :: Vf.CLI.Doctor.check()
  def version_check(name, bin, pattern, minimum, severities) do
    with {:ok, {out, 0}} <- Exec.run(bin, ["--version"]),
         [_all, version] <- Regex.run(pattern, out) do
      if at_least?(version, minimum),
        do: {:pass, "#{name} #{version} (minimum #{minimum})"},
        else: {Keyword.fetch!(severities, :older), "#{name} #{version} is older than the minimum #{minimum}"}
    else
      _unreadable -> {Keyword.fetch!(severities, :unreadable), "#{name}: could not read the version from #{bin}"}
    end
  end

  @doc "Returns true when a dotted version is at least a dotted minimum. A missing patch counts as 0."
  @spec at_least?(String.t(), String.t()) :: boolean()
  def at_least?(version, minimum), do: numbers(version) >= numbers(minimum)

  defp numbers(version) do
    version
    |> String.split(".")
    |> Enum.map(&String.to_integer/1)
    |> Kernel.++([0, 0, 0])
    |> Enum.take(3)
  end

  @doc "Returns the executable called `name` on the PATH in `env`, or nil."
  @spec on_path(String.t(), map()) :: Path.t() | nil
  def on_path(name, env) do
    case :os.find_executable(String.to_charlist(name), String.to_charlist(Map.get(env, "PATH", ""))) do
      false -> nil
      path -> List.to_string(path)
    end
  end
end
