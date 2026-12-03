defmodule Vf.Sign.Support do
  @moduledoc """
  Test helpers for the signing tests: temporary directories and repositories that are removed when
  the test exits, and ssh key pairs made by `ssh-keygen`, with no passphrase.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc "Creates an empty temporary directory, removed when the test exits, and returns its path."
  @spec tmp_dir(String.t()) :: Path.t()
  def tmp_dir(name) do
    dir =
      Path.join(
        System.tmp_dir!(),
        "#{name}_#{System.unique_integer([:positive])}_#{System.os_time()}"
      )

    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    dir
  end

  @doc "Copies the test repository template into a new temporary directory, and returns the copy's path."
  @spec repo() :: Path.t()
  def repo, do: Vf.TestRepo.copy(Path.join(tmp_dir("vf_sign_repo"), "repo"))

  @doc """
  Makes an ed25519 key pair named `name` in `dir`, and returns the path of the private key. The
  public key is the same path with `.pub`.
  """
  @spec ssh_key(Path.t(), String.t()) :: Path.t()
  def ssh_key(dir, name) do
    path = Path.join(dir, name)

    {_out, 0} =
      System.cmd("ssh-keygen", [
        "-q",
        "-t",
        "ed25519",
        "-N",
        "",
        "-C",
        "vf@example.invalid",
        "-f",
        path
      ])

    path
  end

  @doc "Writes an allowed signers file in `dir` that lists the public keys of `keys`, and returns its path."
  @spec allowed_signers(Path.t(), [Path.t()]) :: Path.t()
  def allowed_signers(dir, keys) do
    path = Path.join(dir, "allowed_signers")
    lines = Enum.map(keys, &"vf@example.invalid #{public_line(&1)}\n")
    File.write!(path, lines)
    path
  end

  # The public key line of a key pair, `<type> <base64> <comment>`.
  defp public_line(key), do: key |> Kernel.<>(".pub") |> File.read!() |> String.trim()
end
