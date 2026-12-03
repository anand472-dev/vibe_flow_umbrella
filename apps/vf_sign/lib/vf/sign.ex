defmodule Vf.Sign do
  @moduledoc """
  Signed commits for `vf commit`. Git does the signing: vf asks for it with `-S`, and git reads the
  key and the format from its configuration (`user.signingkey`, `gpg.format`). The format is `ssh`
  (git runs `ssh-keygen`) or `openpgp`, the default (git runs `gpg`). vf never holds or reads a
  private key, and never runs `ssh-keygen` or `gpg` itself.

  `vf commit` makes its commit with `git commit-tree`, which ignores `commit.gpgsign`. So an unset
  flag reads `commit.gpgsign` and `user.signingkey` through the backend, and turns them into the
  `commit-tree` arguments (`commit_tree_flag/3`).

  ## Signer failures

  `commit_tree/5` reports a signer failure as `{:signing_failed, code, output}`, where `code` is git's
  exit status and `output` is what git printed. The rule is exact. The `commit-tree` call asked for a
  signature (its flag is `-S` or `-S<keyid>`), and its output contains one of these: `failed to sign`
  (gpg), `signing` (git's ssh messages, such as "user.signingKey needs to be set for ssh signing"),
  `Couldn't load public key` or `No private key found` (ssh-keygen, for a key path that is missing or
  holds no key), or `cannot exec` (a signer program that does not exist). Any other failure keeps its
  `Vf.Git.Error.t()` tag, such as an unknown tree or parent.

  The exit status is not the test. git exits 1 for a missing key path and 128 for a missing signing
  key, which it reports with `fatal`. The wrapper runs `commit-tree` with `LC_ALL=C`, so git's words
  are English whatever the locale. The tests pin a missing key path, an ssh format with no signing
  key, a missing ssh program and a failing gpg as `signing_failed`, and an unknown parent with a
  signing flag as a failed call.

  ## Signature status

  `signature/3` names git's `%G?` letter: `G` is `:good`, `B` is `:bad`, `U` is `:unknown_validity`
  (a good signature by a key that the allowed signers do not list), `X` is `:expired_signature`, `Y`
  is `:expired_key`, `R` is `:revoked_key`, `E` is `:cannot_check`, and `N` is `:none`. Without
  `gpg.ssh.allowedSignersFile`, git reads a signed `ssh` commit as `N`, with an error on stderr, not
  as `E`. So a signed commit reads `:none` until that file is set.

  The backend's `config_get/2` reads the effective configuration, the local value and then the global
  one, as git does. So an unset flag sees a `commit.gpgsign` or `user.signingkey` that is set only in
  the global configuration, and signs the commit when git would.
  """

  alias Vf.Git.Backend

  @typedoc "A signing flag of `vf commit`: on (`-S`), off (`--no-gpg-sign`), or unset (read from the configuration)."
  @type flag :: :on | :off | :unset

  @typedoc "The signature status of a commit, named from git's `%G?` letter."
  @type status ::
          :good
          | :bad
          | :unknown_validity
          | :expired_signature
          | :expired_key
          | :revoked_key
          | :cannot_check
          | :none

  @typedoc "The error of `commit_tree/5`: a signer failure, or any other error of the backend."
  @type error ::
          Backend.error() | {:signing_failed, code :: non_neg_integer(), output :: String.t()}

  @statuses %{
    "G" => :good,
    "B" => :bad,
    "U" => :unknown_validity,
    "X" => :expired_signature,
    "Y" => :expired_key,
    "R" => :revoked_key,
    "E" => :cannot_check,
    "N" => :none
  }

  @doc """
  Returns the `commit-tree` signing arguments of a flag.

  `:on` is `["-S"]` and `:off` is `["--no-gpg-sign"]`. Neither makes a git call. `:unset` reads
  `commit.gpgsign` and `user.signingkey` through `backend`. It is `["--no-gpg-sign"]` unless
  `commit.gpgsign` is true (`true`, `yes`, `on` or `1`, in any case). A true setting is `["-S"]`,
  or `["-S<key>"]` when `user.signingkey` is set. An error of a read is returned as it is.
  """
  @spec commit_tree_flag(module(), Backend.handle(), flag()) ::
          {:ok, [String.t()]} | {:error, Backend.error()}
  def commit_tree_flag(_backend, _handle, :on), do: {:ok, ["-S"]}
  def commit_tree_flag(_backend, _handle, :off), do: {:ok, ["--no-gpg-sign"]}

  def commit_tree_flag(backend, handle, :unset) do
    with {:ok, gpgsign} <- backend.config_get(handle, "commit.gpgsign"),
         {:ok, key} <- backend.config_get(handle, "user.signingkey") do
      {:ok, unset_flags(gpgsign, key)}
    end
  end

  @doc """
  Makes a commit of the index tree on `parent` (nil for a root commit), signed as `flag` says. It moves
  no ref. A signer failure is `{:signing_failed, code, output}`, by the rule in the moduledoc. Any
  other failure is the backend's error.
  """
  @spec commit_tree(module(), Backend.handle(), Backend.oid() | nil, String.t(), flag()) ::
          {:ok, Backend.oid()} | {:error, error()}
  def commit_tree(backend, handle, parent, message, flag) do
    with {:ok, flags} <- commit_tree_flag(backend, handle, flag) do
      classify(backend.commit_index_signed(handle, parent, message, flags), flags)
    end
  end

  @doc """
  Reads the signature status of `commit` (a revision), and names it. A letter that git does not
  define is `{:parse, letter}`.
  """
  @spec signature(module(), Backend.handle(), String.t()) :: {:ok, status()} | {:error, error()}
  def signature(backend, handle, commit) do
    with {:ok, letter} <- backend.commit_signature(handle, commit) do
      case Map.fetch(@statuses, letter) do
        {:ok, status} -> {:ok, status}
        :error -> {:error, {:parse, letter}}
      end
    end
  end

  defp unset_flags(gpgsign, key) do
    cond do
      not truthy?(gpgsign) -> ["--no-gpg-sign"]
      key in [nil, ""] -> ["-S"]
      true -> ["-S" <> key]
    end
  end

  defp truthy?(nil), do: false
  defp truthy?(value), do: String.downcase(value) in ~w(true yes on 1)

  # A failed commit-tree that asked for a signature, and whose output names the signing step, is a signer failure.
  defp classify({:error, {:failed, code, output}} = error, flags) do
    if signing?(flags) and signer_output?(output),
      do: {:error, {:signing_failed, code, output}},
      else: error
  end

  defp classify(result, _flags), do: result

  defp signing?(["-S" <> _keyid]), do: true
  defp signing?(_flags), do: false

  defp signer_output?(output),
    do:
      Regex.match?(
        ~r/failed to sign|signing|Couldn't load public key|No private key found|cannot exec/,
        output
      )
end
