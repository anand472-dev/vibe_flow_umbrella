defmodule Vf.Sign.GlobalConfigTest do
  # Real git and real ssh-keygen. Not async: the test writes the global configuration, which the
  # temporary HOME of the run (test_helper.exs) holds. Sync modules run after the async ones, so no other
  # test reads the global values that this one writes.
  use ExUnit.Case

  alias Vf.Git.{Backend, Wrapper}
  alias Vf.Sign
  alias Vf.Sign.Support
  alias Vf.TestRepo

  # Sets a key in the global configuration, and removes it when the test exits.
  defp set_global!(key, value) do
    {_out, 0} = System.cmd("git", ["config", "--global", key, value], stderr_to_stdout: true)

    on_exit(fn ->
      System.cmd("git", ["config", "--global", "--unset", key], stderr_to_stdout: true)
    end)
  end

  setup do
    keys = Support.tmp_dir("vf_sign_global_keys")
    signer = Support.ssh_key(keys, "signer")
    root = Support.repo()
    handle = Backend.handle(root)

    # The template sets commit.gpgsign to false in the repository. The repository must not decide, so
    # the key is removed, and the global value is the one an unset flag reads.
    TestRepo.git!(root, ["config", "--local", "--unset", "commit.gpgsign"])

    set_global!("gpg.format", "ssh")
    set_global!("user.signingkey", signer <> ".pub")
    set_global!("commit.gpgsign", "true")

    # The allowed signers are in the repository, so a signed commit reads :good, not :none.
    file = Support.allowed_signers(keys, [signer])
    :ok = Wrapper.config_set(handle, "gpg.ssh.allowedSignersFile", file)

    %{root: root, handle: handle, signer: signer}
  end

  test "an unset flag with commit.gpgsign true in the global config signs the commit", ctx do
    assert {:ok, ["-S" <> key]} = Sign.commit_tree_flag(Wrapper, ctx.handle, :unset)
    assert key == ctx.signer <> ".pub"

    File.write!(Path.join(ctx.root, "a.txt"), "a.txt\n")
    TestRepo.git!(ctx.root, ["add", "a.txt"])
    parent = TestRepo.git!(ctx.root, ["rev-parse", "HEAD"])

    assert {:ok, oid} = Sign.commit_tree(Wrapper, ctx.handle, parent, "vf: a.txt", :unset)
    assert TestRepo.git!(ctx.root, ["cat-file", "-p", oid]) =~ "BEGIN SSH SIGNATURE"
    assert {:ok, :good} = Sign.signature(Wrapper, ctx.handle, oid)
  end

  test "a commit.gpgsign false in the repository overrides the global true", ctx do
    :ok = Wrapper.config_set(ctx.handle, "commit.gpgsign", "false")

    assert {:ok, ["--no-gpg-sign"]} = Sign.commit_tree_flag(Wrapper, ctx.handle, :unset)
  end
end
