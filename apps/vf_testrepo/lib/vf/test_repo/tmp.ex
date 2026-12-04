defmodule Vf.TestRepo.Tmp do
  @moduledoc """
  Temporary paths for the tests (test-only).

  Every path of one run sits under one root, `vf-test-<random>` in the system temporary
  directory, and each path has its own random suffix, so two runs never share a path.

  The root is removed when the VM stops, whether the tests passed or failed. A VM that crashes
  or is killed cannot do that, so the first call of a new run also removes the roots of runs
  whose VM is no longer alive. A root whose owner file is missing is kept: its run may be
  writing it now.
  """

  @prefix "vf-test-"
  @key {__MODULE__, :root}
  @lock {__MODULE__, :root}

  @doc "A path under the run's root, with a random suffix. Nothing is created."
  @spec dir(String.t()) :: Path.t()
  def dir(name), do: Path.join(root(), "#{slug(name)}-#{random()}")

  @doc "The root of this run. The first call creates it, removes the roots of dead runs, and arranges its removal at exit."
  @spec root() :: Path.t()
  def root do
    case :persistent_term.get(@key, nil) do
      nil -> :global.trans({@lock, :root}, &create/0)
      root -> root
    end
  end

  defp create, do: :persistent_term.get(@key, nil) || make_root()

  defp make_root do
    root = Path.join(System.tmp_dir!(), @prefix <> random())
    File.mkdir_p!(root)
    File.write!(Path.join(root, "owner"), List.to_string(:os.getpid()))
    sweep()
    System.at_exit(&__MODULE__.remove_root/1)
    :persistent_term.put(@key, root)
    root
  end

  # coveralls-ignore-start
  # Runs when the VM stops, so no test can call it. It is a named function, not a closure:
  # a closure made by this module is invalid once the module is reloaded in the VM.
  @doc "Removes this run's root. Called by the VM at exit."
  @spec remove_root(term()) :: :ok
  def remove_root(_status), do: remove(:persistent_term.get(@key))
  # coveralls-ignore-stop

  @doc "Removes a root and everything under it. A root that is already gone is not an error."
  @spec remove(Path.t()) :: :ok
  def remove(root) do
    _removed = File.rm_rf(root)
    :ok
  end

  @doc "Removes the roots of the runs whose VM is no longer alive. A root without an owner file is kept."
  @spec sweep() :: :ok
  def sweep do
    System.tmp_dir!()
    |> Path.join(@prefix <> "*")
    |> Path.wildcard()
    |> Enum.reject(&live?/1)
    |> Enum.each(&File.rm_rf!/1)
  end

  defp live?(root) do
    case File.read(Path.join(root, "owner")) do
      {:ok, pid} -> alive?(String.trim(pid))
      {:error, _reason} -> true
    end
  end

  defp alive?(pid),
    do: match?({_output, 0}, System.cmd("kill", ["-0", pid], stderr_to_stdout: true))

  defp slug(name) do
    name
    |> to_string()
    |> String.replace(~r/[^A-Za-z0-9]+/, "-")
    |> String.slice(0, 40)
  end

  defp random, do: Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false)
end
