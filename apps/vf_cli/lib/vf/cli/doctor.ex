defmodule Vf.CLI.Doctor do
  @moduledoc """
  `vf doctor` (design/vf_cli.md). It prints one `PASS`, `WARN` or `FAIL` line for each
  check, in the order of §5, and returns the exit code of §4. It changes nothing on disk.
  It makes a network request only with `--probe`, and only for the forge's auth probe.

  Options for `run/3` and `main/4`:

    * `:probe` (default `false`): run the forge's auth probe.
    * `:registry` (default empty): the forge adapters, as `Vf.Forge.Registry`.
    * `:agents` (default the built-in agents): the commit-message agents, by name.
  """

  alias Vf.CLI.Doctor.{Delivery, Forge, Tools}
  alias Vf.Config
  alias Vf.Config.Loaded
  alias Vf.Git.Backend
  alias Vf.Git.Wrapper, as: GitWrapper

  @usage "usage: vf doctor [--probe]\n"

  @typedoc "One check: its status, and its text. `:missing` is a required tool that is not on PATH."
  @type check :: {:pass | :warn | :fail | :missing, String.t()}

  @doc """
  Runs `vf doctor` with the command line arguments. Returns the exit code, stdout and
  stderr. Any argument other than `--probe` is a usage error (exit 2).
  """
  @spec main([String.t()], Path.t(), %{String.t() => String.t()}, keyword()) ::
          {0 | 1 | 2 | 127, String.t(), String.t()}
  def main(args, cwd, env, opts \\ []) do
    case parse(args) do
      {:ok, probe?} ->
        {code, report} = run(cwd, env, Keyword.put(opts, :probe, probe?))
        {code, report, ""}

      :error ->
        {2, "", @usage}
    end
  end

  defp parse([]), do: {:ok, false}
  defp parse(["--probe"]), do: {:ok, true}
  defp parse(_args), do: :error

  @doc """
  Runs the checks for `cwd` with the environment `env`. Every tool is looked for on the
  PATH in `env`. Returns the exit code and the report.
  """
  @spec run(Path.t(), %{String.t() => String.t()}, keyword()) :: {0 | 1 | 127, String.t()}
  def run(cwd, env, opts \\ []) do
    case Tools.on_path("git", env) do
      nil ->
        {127, report([{:missing, "git is not on PATH; install git #{Tools.min_git()} or later"}])}

      git ->
        checks = checks(cwd, env, git, opts)
        {exit_code(checks), report(checks)}
    end
  end

  @doc "Describes a policy or config error in one line."
  @spec describe(term()) :: String.t()
  def describe({:precondition, message}), do: message
  def describe({:invalid, key, reason}), do: "#{key}: #{reason}"
  def describe({:unreadable, path}), do: "cannot read #{path}"

  defp checks(cwd, env, git, opts) do
    {location, repo_checks} = repository(cwd, env)
    {policy_checks, loaded} = policy(location, env)

    Tools.git_check(git) ++
      Tools.just_checks(location, loaded, env) ++
      Tools.agent_checks(loaded, env, Keyword.get(opts, :agents, Tools.agents())) ++
      repo_checks ++
      policy_checks ++
      Delivery.checks(Config.user_file(env), env) ++
      Forge.checks(location, loaded, env, opts)
  end

  # The repository root, nil outside a repository, or :broken when a `.git` is there but git
  # cannot read it. The policy is then not checked (DR-I5).
  defp repository(cwd, env) do
    case GitWrapper.root(Backend.handle(cwd, env)) do
      {:ok, root} -> {root, [{:pass, "repository #{root}"}]}
      {:error, _reason} -> unreadable_or_outside(cwd)
    end
  end

  defp unreadable_or_outside(cwd) do
    if git_marker?(Path.expand(cwd)) do
      {:broken, [{:fail, "cannot read the git repository at #{cwd}; its policy is not checked"}]}
    else
      {nil, [{:warn, "not inside a git repository; the repository policy is not read"}]}
    end
  end

  # A `.git` in this directory or any parent means a repository is there.
  defp git_marker?(dir) do
    cond do
      File.exists?(Path.join(dir, ".git")) -> true
      Path.dirname(dir) == dir -> false
      true -> git_marker?(Path.dirname(dir))
    end
  end

  defp policy(:broken, _env), do: {[], nil}

  defp policy(location, env) do
    case Config.load(location, Config.user_file(env), env) do
      {:ok, %Loaded{} = loaded} -> {policy_lines(location, env, loaded), loaded}
      {:error, reason} -> {[{:fail, "policy: #{describe(reason)}"}], nil}
    end
  end

  defp policy_lines(location, env, %Loaded{policy: policy, warnings: warnings}) do
    namespace_lines(location, env) ++
      [{:pass, "policy #{Config.fingerprint(policy)}"}] ++
      Enum.map(warnings, &{:warn, "policy: #{&1}"})
  end

  # A namespace is optional (vf_config §8). Reading it cannot fail here, because the policy
  # loaded from the same repository.
  defp namespace_lines(location, env) when is_binary(location) do
    case Config.namespace(location, env) do
      {:ok, nil} ->
        [{:warn, "repository has no namespace; the user file and runtime variables are not read"}]

      _named ->
        []
    end
  end

  defp namespace_lines(_location, _env), do: []

  defp report(checks) do
    Enum.map_join(checks, fn {status, text} -> "#{label(status)} #{text}\n" end)
  end

  defp label(:pass), do: "PASS"
  defp label(:warn), do: "WARN"
  defp label(status) when status in [:fail, :missing], do: "FAIL"

  # 127 is the missing-tool code, and it outranks a failed check (design §4).
  defp exit_code(checks) do
    cond do
      Enum.any?(checks, &match?({:missing, _}, &1)) -> 127
      Enum.any?(checks, &match?({:fail, _}, &1)) -> 1
      true -> 0
    end
  end
end
