defmodule Vf.Sign.ClassifyTest do
  # The signer-failure rule and the letter mapping, with a backend that answers from its handle.
  use ExUnit.Case, async: true

  alias Vf.Sign

  defmodule Fake do
    @moduledoc false
    # `commit` is the result of commit_index_signed/4, or :echo, which returns the flags it was given.
    def config_get(%{config: config}, key), do: {:ok, Map.get(config, key)}

    def commit_index_signed(%{commit: :echo}, _parent, _message, flags),
      do: {:ok, Enum.join(flags, " ")}

    def commit_index_signed(%{commit: result}, _parent, _message, _flags), do: result

    def commit_signature(%{letter: letter}, _commit), do: letter
  end

  defp handle(attrs),
    do: Map.merge(%{config: %{}, commit: {:ok, "abc"}, letter: {:ok, "G"}}, Map.new(attrs))

  describe "commit_tree/5" do
    test "the flags reach commit-tree as the flag gives them" do
      assert {:ok, "-S"} = Sign.commit_tree(Fake, handle(commit: :echo), nil, "m", :on)

      assert {:ok, "--no-gpg-sign"} =
               Sign.commit_tree(Fake, handle(commit: :echo), nil, "m", :off)
    end

    test "a failure whose output names the signing step, for a commit that asked for a signature, is signing_failed" do
      output = "error: gpg failed to sign the data:\n"

      result =
        Sign.commit_tree(Fake, handle(commit: {:error, {:failed, 1, output}}), nil, "m", :on)

      assert result == {:error, {:signing_failed, 1, output}}
    end

    test "every message that the rule names is a signer failure, whatever its status" do
      messages = [
        "error: gpg failed to sign the data:",
        "error: user.signingKey needs to be set for ssh signing",
        "fatal: either user.signingkey or gpg.ssh.defaultKeyCommand needs to be configured",
        "error: Couldn't load public key /keys/missing.pub",
        "error: No private key found for public key \"/keys/signer.pub\"",
        "fatal: cannot exec '/nonexistent/ssh-keygen': No such file or directory"
      ]

      for message <- messages do
        result =
          Sign.commit_tree(Fake, handle(commit: {:error, {:failed, 128, message}}), nil, "m", :on)

        assert result == {:error, {:signing_failed, 128, message}}, message
      end
    end

    test "an unset flag that reads a signing key is a signing request too" do
      config = %{"commit.gpgsign" => "true", "user.signingkey" => "/keys/signer.pub"}
      output = "error: gpg failed to sign the data:\n"

      result =
        Sign.commit_tree(
          Fake,
          handle(config: config, commit: {:error, {:failed, 1, output}}),
          nil,
          "m",
          :unset
        )

      assert result == {:error, {:signing_failed, 1, output}}
    end

    test "a signer message for a commit that did not ask for a signature is a failed call" do
      failure = {:error, {:failed, 1, "error: gpg failed to sign the data:\n"}}

      assert Sign.commit_tree(Fake, handle(commit: failure), nil, "m", :off) == failure
    end

    test "an unset flag with no commit.gpgsign is not a signing request" do
      failure = {:error, {:failed, 1, "error: gpg failed to sign the data:\n"}}

      assert Sign.commit_tree(Fake, handle(commit: failure), nil, "m", :unset) == failure
    end

    test "a signing request whose output names no signing step is a failed call, whatever its status" do
      result =
        Sign.commit_tree(Fake, handle(commit: {:error, {:failed, 1, "boom"}}), nil, "m", :on)

      assert result == {:error, {:failed, 1, "boom"}}
    end

    test "an unknown parent with a signing flag is a failed call, not a signer failure" do
      output = "fatal: 0123456789abcdef is not a valid object\n"

      result =
        Sign.commit_tree(Fake, handle(commit: {:error, {:failed, 128, output}}), nil, "m", :on)

      assert result == {:error, {:failed, 128, output}}
    end

    test "a success and a refusal of the backend are returned as they are" do
      assert {:ok, "abc"} = Sign.commit_tree(Fake, handle(commit: {:ok, "abc"}), nil, "m", :on)

      refusal = {:error, {:not_available, "not built"}}

      assert {:error, {:not_available, "not built"}} =
               Sign.commit_tree(Fake, handle(commit: refusal), nil, "m", :on)
    end
  end

  describe "signature/3" do
    test "each letter of git's %G? names its status" do
      letters = [
        {"G", :good},
        {"B", :bad},
        {"U", :unknown_validity},
        {"X", :expired_signature},
        {"Y", :expired_key},
        {"R", :revoked_key},
        {"E", :cannot_check},
        {"N", :none}
      ]

      for {letter, status} <- letters do
        assert {:ok, ^status} = Sign.signature(Fake, handle(letter: {:ok, letter}), "HEAD")
      end
    end

    test "a letter that git does not define is a parse error" do
      assert {:error, {:parse, "Z"}} = Sign.signature(Fake, handle(letter: {:ok, "Z"}), "HEAD")
    end

    test "a backend error is returned as it is" do
      assert {:error, {:failed, 128, "fatal"}} =
               Sign.signature(Fake, handle(letter: {:error, {:failed, 128, "fatal"}}), "HEAD")
    end
  end
end
