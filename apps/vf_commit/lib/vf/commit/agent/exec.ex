defmodule Vf.Commit.Agent.Exec do
  @moduledoc """
  The process runner of the commit-message agents (C18 exec spec). `run/3` runs one
  `Vf.Commit.Agent.CommandSpec` and returns its `Vf.Commit.Agent.RawOutput`. It is the runner seam
  of the commit action, and it starts an agent CLI only through `Vf.Exec`, with the argv as a list
  and no shell (I1). The child's environment is cleared, then only the names in `env_allow` are
  copied from the parent (I2). A child that runs past the spec's timeout is killed by `Vf.Exec`.

  `cd` is the child's working directory, or nil for the directory of this process. Exit codes are
  returned in `RawOutput.exit`, not as errors. Stdout and stderr arrive merged from `Vf.Exec`, so
  `stderr` is empty.

  Not built in this build, and each is refused with `{:error, {:io, _}}`: stdin (`Vf.Exec` refuses
  `:input`, and the stdin spike of the C18 exec spec is open), a pseudo-terminal (ADR-E11) and an
  output file. `version/2` runs `<binary> --version` for the doctor probe.
  """

  alias Vf.Commit.Agent
  alias Vf.Commit.Agent.{CommandSpec, RawOutput}

  defstruct env_allow: [], cd: nil

  @type t :: %__MODULE__{env_allow: [String.t()], cd: Path.t() | nil}

  @doc """
  Runs `spec` and returns its output. `needs_pty?` is the adapter's `needs_pty/0`. A pseudo-terminal,
  an output file and stdin are refused, as the moduledoc says. A missing program is `not_found`, and
  a timeout is `{:timeout, spec.timeout}`.
  """
  @spec run(t(), CommandSpec.t(), boolean()) ::
          {:ok, RawOutput.t()} | {:error, Agent.agent_error()}
  def run(%__MODULE__{} = exec, %CommandSpec{} = spec, needs_pty?) do
    cond do
      needs_pty? ->
        {:error, {:io, "a pseudo-terminal is not built in this build"}}

      spec.output_file != nil ->
        {:error, {:io, "an output file is not built in this build"}}

      spec.stdin != nil ->
        {:error, {:io, "stdin is not built in this build: Vf.Exec refuses input"}}

      true ->
        start(exec, spec)
    end
  end

  @doc "Runs `<binary> --version` and returns its trimmed output, or the reason it failed."
  @spec version(String.t(), non_neg_integer()) ::
          {:ok, String.t()} | {:error, Agent.agent_error()}
  def version(binary, timeout) do
    case find(binary) do
      nil ->
        {:error, {:not_found, binary}}

      path ->
        case run_found(path, ["--version"], timeout, [], nil) do
          {:ok, %RawOutput{exit: 0, stdout: output}} -> {:ok, String.trim(output)}
          {:ok, %RawOutput{exit: code, stdout: output}} -> {:error, {:exit, code, output}}
          {:error, _reason} = error -> error
        end
    end
  end

  defp start(exec, %CommandSpec{argv: [binary | args], timeout: timeout}) do
    case find(binary) do
      nil -> {:error, {:not_found, binary}}
      path -> run_found(path, args, timeout, env(exec), exec.cd)
    end
  end

  defp start(_exec, %CommandSpec{argv: []}), do: {:error, {:not_found, ""}}

  # `Vf.Exec` returns an error only for a timeout, or a process it could not start (a spawn error, which
  # carries the reason). The input it refuses and the directory it checks are never given here.
  defp run_found(path, args, timeout, env, cd) do
    case Vf.Exec.run(path, args, timeout: timeout, env: env, cd: cd) do
      {:ok, {output, code}} ->
        {:ok, %RawOutput{stdout: output, stderr: "", exit: code, output_file: nil}}

      {:error, :timeout} ->
        {:error, {:timeout, timeout}}

      {:error, {:spawn, message}} ->
        {:error, {:io, message}}
    end
  end

  # The program is looked up on the PATH of this VM, which is the PATH that `Vf.Exec` passes on.
  defp find(binary) do
    case :os.find_executable(String.to_charlist(binary)) do
      false -> nil
      path -> List.to_string(path)
    end
  end

  defp env(%__MODULE__{env_allow: names}) do
    Enum.flat_map(names, fn name ->
      case System.get_env(name) do
        nil -> []
        value -> [{name, value}]
      end
    end)
  end
end
