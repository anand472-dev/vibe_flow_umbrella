defmodule Vf.Sign.SshTest do
  # Real git and real ssh-keygen: a commit is signed by git with an ed25519 key, and read back by git.
  use ExUnit.Case, async: true

  alias Vf.Git.{Backend, Wrapper}
  alias Vf.Sign
  alias Vf.Sign.Support
  alias Vf.TestRepo

  setup do
    keys = Support.tmp_dir("vf_sign_keys")
    signer = Support.ssh_key(keys, "signer")
    root = Support.repo()
    handle = Backend.handle(root)

    :ok = Wrapper.config_set(handle, "gpg.format", "ssh")
    :ok = Wrapper.config_set(handle, "user.signingkey", signer <> ".pub")

    %{keys: keys, root: root, handle: handle, signer: signer}
  end

  # Stages a new file, and makes a commit of the index on HEAD with `flag`. Returns the result.
  defp attempt(ctx, name, flag) do
    File.write!(Path.join(ctx.root, name), "#{name}\n")
    TestRepo.git!(ctx.root, ["add", name])
    parent = TestRepo.git!(ctx.root, ["rev-parse", "HEAD"])
    Sign.commit_tree(Wrapper, ctx.handle, parent, "vf: #{name}", flag)
  end

  defp commit(ctx, name, flag) do
    assert {:ok, oid} = attempt(ctx, name, flag)
    oid
  end

  defp allow(ctx, keys) do
    file = Support.allowed_signers(ctx.keys, keys)
    :ok = Wrapper.config_set(ctx.handle, "gpg.ssh.allowedSignersFile", file)
  end

  describe "a commit signed with an ssh key" do
    test "reads :good once the allowed signers list the key, and is a signed commit on its parent",
         ctx do
      allow(ctx, [ctx.signer])

      oid = commit(ctx, "a.txt", :on)

      assert TestRepo.git!(ctx.root, ["cat-file", "-p", oid]) =~ "BEGIN SSH SIGNATURE"
      assert TestRepo.git!(ctx.root, ["log", "-1", "--format=%s", oid]) == "vf: a.txt"
      assert {:ok, :good} = Sign.signature(Wrapper, ctx.handle, oid)
    end

    test "an unsigned commit reads :none", ctx do
      allow(ctx, [ctx.signer])

      oid = commit(ctx, "a.txt", :off)

      refute TestRepo.git!(ctx.root, ["cat-file", "-p", oid]) =~ "gpgsig"
      assert {:ok, :none} = Sign.signature(Wrapper, ctx.handle, oid)
    end

    test "without gpg.ssh.allowedSignersFile git cannot check the signature, so it reads :none",
         ctx do
      oid = commit(ctx, "a.txt", :on)

      assert {:ok, :none} = Sign.signature(Wrapper, ctx.handle, oid)
    end

    test "a commit by a key that the allowed signers do not list reads :unknown_validity, not :good",
         ctx do
      allow(ctx, [ctx.signer])
      other = Support.ssh_key(ctx.keys, "other")
      :ok = Wrapper.config_set(ctx.handle, "user.signingkey", other <> ".pub")

      oid = commit(ctx, "a.txt", :on)

      assert {:ok, :unknown_validity} = Sign.signature(Wrapper, ctx.handle, oid)
    end

    test "a commit changed after it was signed reads :bad", ctx do
      allow(ctx, [ctx.signer])
      oid = commit(ctx, "a.txt", :on)
      {text, 0} = System.cmd("git", ["cat-file", "commit", oid], cd: ctx.root)
      changed_path = Path.join(ctx.keys, "changed_commit")
      File.write!(changed_path, String.replace(text, "vf: a.txt", "vf: changed"))
      changed = TestRepo.git!(ctx.root, ["hash-object", "-t", "commit", "-w", changed_path])

      assert {:ok, :bad} = Sign.signature(Wrapper, ctx.handle, changed)
    end

    test "the unset flag signs with the configured key, read from commit.gpgsign and user.signingkey",
         ctx do
      allow(ctx, [ctx.signer])
      :ok = Wrapper.config_set(ctx.handle, "commit.gpgsign", "true")

      oid = commit(ctx, "a.txt", :unset)

      assert TestRepo.git!(ctx.root, ["cat-file", "-p", oid]) =~ "BEGIN SSH SIGNATURE"
      assert {:ok, :good} = Sign.signature(Wrapper, ctx.handle, oid)
    end
  end

  describe "signer failures" do
    test "a signing key path that does not exist is signing_failed, and moves no ref", ctx do
      :ok = Wrapper.config_set(ctx.handle, "user.signingkey", Path.join(ctx.keys, "missing.pub"))
      head = TestRepo.git!(ctx.root, ["rev-parse", "HEAD"])

      assert {:error, {:signing_failed, 1, output}} = attempt(ctx, "a.txt", :on)
      assert output != ""
      assert TestRepo.git!(ctx.root, ["rev-parse", "HEAD"]) == head
    end

    test "ssh format with no signing key is signing_failed, with git's fatal status", ctx do
      TestRepo.git!(ctx.root, ["config", "--local", "--unset", "user.signingkey"])

      assert {:error, {:signing_failed, 128, output}} = attempt(ctx, "a.txt", :on)
      assert output =~ "signingkey"
    end

    test "a signer program that does not exist is signing_failed", ctx do
      :ok = Wrapper.config_set(ctx.handle, "gpg.ssh.program", "/nonexistent/ssh-keygen")

      assert {:error, {:signing_failed, 1, output}} = attempt(ctx, "a.txt", :on)
      assert output =~ "cannot exec"
    end

    test "a failing gpg is signing_failed for the openpgp format", ctx do
      :ok = Wrapper.config_set(ctx.handle, "gpg.format", "openpgp")
      :ok = Wrapper.config_set(ctx.handle, "gpg.program", System.find_executable("false"))

      assert {:error, {:signing_failed, 1, _output}} = attempt(ctx, "a.txt", :on)
    end

    test "an unknown parent with a signing flag is a failed call, not a signer failure", ctx do
      missing = "0123456789abcdef0123456789abcdef01234567"

      assert {:error, {:failed, 128, _output}} =
               Sign.commit_tree(Wrapper, ctx.handle, missing, "vf: bad", :on)
    end
  end
end
