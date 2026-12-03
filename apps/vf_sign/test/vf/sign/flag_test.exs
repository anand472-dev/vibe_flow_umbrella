defmodule Vf.Sign.FlagTest do
  use ExUnit.Case, async: true

  alias Vf.Git.{Backend, Wrapper}
  alias Vf.Sign
  alias Vf.Sign.Support
  alias Vf.TestRepo

  describe "on and off" do
    test "on is -S and off is --no-gpg-sign, and neither reads git" do
      # The path is not a directory, so any git call would fail.
      no_repo =
        Backend.handle(
          Path.join(System.tmp_dir!(), "vf_sign_no_repo_#{System.unique_integer([:positive])}")
        )

      assert {:ok, ["-S"]} = Sign.commit_tree_flag(Wrapper, no_repo, :on)
      assert {:ok, ["--no-gpg-sign"]} = Sign.commit_tree_flag(Wrapper, no_repo, :off)
    end
  end

  describe "unset reads commit.gpgsign and user.signingkey from the repository" do
    setup do
      root = Support.repo()

      # The template sets commit.gpgsign to false. An unset flag needs the key to be absent, so it is removed.
      TestRepo.git!(root, ["config", "--local", "--unset", "commit.gpgsign"])
      %{root: root, handle: Backend.handle(root)}
    end

    test "commit.gpgsign not set gives --no-gpg-sign", %{handle: handle} do
      assert {:ok, ["--no-gpg-sign"]} = Sign.commit_tree_flag(Wrapper, handle, :unset)
    end

    test "commit.gpgsign false gives --no-gpg-sign, even with a signing key", %{handle: handle} do
      :ok = Wrapper.config_set(handle, "commit.gpgsign", "false")
      :ok = Wrapper.config_set(handle, "user.signingkey", "/keys/signer.pub")

      assert {:ok, ["--no-gpg-sign"]} = Sign.commit_tree_flag(Wrapper, handle, :unset)
    end

    test "commit.gpgsign true with no signing key gives -S, and git picks the key", %{
      handle: handle
    } do
      :ok = Wrapper.config_set(handle, "commit.gpgsign", "true")

      assert {:ok, ["-S"]} = Sign.commit_tree_flag(Wrapper, handle, :unset)
    end

    test "commit.gpgsign true with a signing key gives -S<key>, attached as commit-tree reads it",
         %{handle: handle} do
      :ok = Wrapper.config_set(handle, "commit.gpgsign", "true")
      :ok = Wrapper.config_set(handle, "user.signingkey", "/keys/signer.pub")

      assert {:ok, ["-S/keys/signer.pub"]} = Sign.commit_tree_flag(Wrapper, handle, :unset)
    end

    test "a true value is read in any case, as git reads it", %{handle: handle} do
      :ok = Wrapper.config_set(handle, "commit.gpgsign", "On")

      assert {:ok, ["-S"]} = Sign.commit_tree_flag(Wrapper, handle, :unset)
    end
  end
end
