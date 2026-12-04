defmodule Vf.Commit.Agent.Fake do
  @moduledoc """
  A scripted commit-message agent for tests (C18 fake spec, AF-1 to AF-3). It implements the
  `Vf.Commit.Agent` callbacks and the runner seam `run/3`, which `Vf.Commit.Agent.Exec.run/3`
  also provides. Each test scripts the output it wants back, so no test needs an agent CLI.

  The callbacks are stateless, so the script is the runner state: a test passes
  `{Vf.Commit.Agent.Fake, Vf.Commit.Agent.Fake.replying("feat: x")}`. `build/1` records the prompt
  in the calling process, and `last_prompt/0` reads it back. Nothing is spawned and no file is
  touched (I1).
  """

  @behaviour Vf.Commit.Agent

  alias Vf.Commit.Agent.{CommandSpec, Prompt, RawOutput}
  alias Vf.Commit.PromptBuilder

  @prompt_key {__MODULE__, :last_prompt}

  defstruct [:stdout, :stderr, :exit]

  @type t :: %__MODULE__{stdout: String.t(), stderr: String.t(), exit: integer()}

  @doc "Returns a script whose run exits 0 and prints `text`."
  @spec replying(String.t()) :: t()
  def replying(text), do: %__MODULE__{stdout: text, stderr: "", exit: 0}

  @doc "Returns a script whose run exits with `code` and prints `stderr`, and no stdout."
  @spec failing(integer(), String.t()) :: t()
  def failing(code, stderr), do: %__MODULE__{stdout: "", stderr: stderr, exit: code}

  @doc "Returns the prompt that the latest `build/1` in this process received, or nil."
  @spec last_prompt() :: Prompt.t() | nil
  def last_prompt, do: Process.get(@prompt_key)

  @impl true
  def name, do: "fake"

  @impl true
  def binary, do: "fake-agent"

  @impl true
  def min_version, do: nil

  @impl true
  def needs_pty, do: false

  @impl true
  def build(%Prompt{} = prompt) do
    Process.put(@prompt_key, prompt)

    %CommandSpec{
      argv: ["fake-agent", "--prompt-from-stdin"],
      stdin: PromptBuilder.build(prompt),
      output_file: nil,
      timeout: 1_000
    }
  end

  @impl true
  def parse(%RawOutput{exit: 0, stdout: stdout}), do: {:ok, stdout}
  def parse(%RawOutput{exit: code, stderr: stderr}), do: {:error, {:exit, code, stderr}}

  @doc "Returns the script's output as a `RawOutput`. It runs no process and reads no file."
  @spec run(t(), CommandSpec.t(), boolean()) :: {:ok, RawOutput.t()}
  def run(%__MODULE__{} = fake, %CommandSpec{}, _needs_pty?) do
    {:ok, %RawOutput{stdout: fake.stdout, stderr: fake.stderr, exit: fake.exit, output_file: nil}}
  end
end
