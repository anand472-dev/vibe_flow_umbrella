defmodule Vf.Forge do
  @moduledoc """
  Behaviour for a forge adapter (vf_interface §5). An adapter serves one flavour and
  implements these callbacks for its state, over both transports.

  Only `protected_branches/1` is optional, and it is planned for a later version. The
  forge never merges: `create_pr/4` opens a review request, `pr_state/2` reports its
  state, and vf integrates locally (D-integrate-local, D-pr-approval).

  `detect/2`, `parse_remote/1` and `flavour_from_name/1` are pure module functions of
  this module, not callbacks (vf_interface §15). Not part of this module: the adapter
  registry, and the `flavour/0` and `open/3` contract that each adapter exports.

  Implementations: one adapter per forge flavour. In this build each is a stub that
  returns `{:error, {:not_available, _}}`.
  """

  alias Vf.Forge.{Capabilities, ForgeRepo}

  @type flavour :: :gitea | :forgejo | :github | :gitlab | {:unknown, host :: String.t()}
  @type transport :: :cli | :api
  @type secret_source :: {:env_var, name :: String.t()} | {:keychain, name :: String.t()}
  @type forge_error ::
          {:auth | :unsupported | :usage | :transport | :not_available, message :: String.t()}
  @typedoc "A release, as the forge reports it (D-release-ref)."
  @type release_ref :: %{id: term(), tag: String.t()}
  @typedoc "A review request from a topic branch into its integration target (D-pr-ref)."
  @type pr_ref :: %{id: term(), source: String.t(), target: String.t()}
  @type pr_state :: :open | :approved | :changes_requested | :closed
  @type handle :: {adapter :: module(), state :: term()}
  @typedoc "The hint `detect/2` takes: a known flavour, or nil for none (D-forge-hint)."
  @type hint :: :gitea | :forgejo | :github | :gitlab | nil

  @known_hosts %{"github.com" => :github, "gitlab.com" => :gitlab, "codeberg.org" => :forgejo}

  @callback flavour(state :: term()) :: flavour()
  @callback repo(state :: term()) :: ForgeRepo.t()
  @callback release_exists(state :: term(), tag :: String.t()) ::
              {:ok, boolean()} | {:error, forge_error()}
  @callback release_by_tag(state :: term(), tag :: String.t()) ::
              {:ok, release_ref()} | {:error, forge_error()}
  @callback create_release(state :: term(), tag :: String.t(), notes :: String.t()) ::
              {:ok, release_ref()} | {:error, forge_error()}
  @callback upload_asset(
              state :: term(),
              release :: release_ref(),
              name :: String.t(),
              bytes :: Enumerable.t()
            ) :: {:ok, :ok} | {:error, forge_error()}
  @callback protected_branches(state :: term()) ::
              {:ok, [String.t()]} | {:error, forge_error()}
  @callback notes_fetch_refspec(state :: term()) :: String.t()
  @callback capabilities(state :: term()) :: Capabilities.t()
  @callback create_pr(
              state :: term(),
              source :: String.t(),
              target :: String.t(),
              title :: String.t()
            ) :: {:ok, pr_ref()} | {:error, forge_error()}
  @callback pr_state(state :: term(), pr :: pr_ref()) ::
              {:ok, pr_state()} | {:error, forge_error()}

  @optional_callbacks protected_branches: 1

  @doc """
  Returns the flavour that a `forge.flavour` policy value names. Only the exact lowercase
  names `forgejo`, `github`, `gitlab` and `gitea` are accepted, so `codeberg` is a usage
  error (D-codeberg, D-forge-flavour-names).
  """
  @spec flavour_from_name(String.t()) ::
          {:ok, :gitea | :forgejo | :github | :gitlab} | {:error, forge_error()}
  def flavour_from_name("gitea"), do: {:ok, :gitea}
  def flavour_from_name("forgejo"), do: {:ok, :forgejo}
  def flavour_from_name("github"), do: {:ok, :github}
  def flavour_from_name("gitlab"), do: {:ok, :gitlab}

  def flavour_from_name(_name),
    do: {:error, {:usage, "forge.flavour must be forgejo, github, gitlab or gitea"}}

  @doc """
  Parses a remote URL into the repository it names. Accepts scp-like, https, http and ssh
  remotes (D-forge-forms). The host is lowercased, the owner is every path segment before
  the last, and the name drops a `.git` suffix. The port is stored only for an explicit
  http(s) port, and an ssh port is checked then dropped (F-I6). A rejected remote is a
  usage error that never repeats the URL (D-forge-error).
  """
  @spec parse_remote(String.t()) :: {:ok, ForgeRepo.t()} | {:error, forge_error()}
  def parse_remote(url) when is_binary(url) do
    cond do
      String.match?(url, ~r/[[:space:]]/) -> rejected()
      String.contains?(url, "://") -> parse_url(url)
      true -> parse_scp(url)
    end
  end

  @doc """
  Returns the flavour of a remote. The URL is parsed first, so a parse error wins even when
  a hint is set. A hint, when given, is the flavour. Otherwise the host decides: github.com,
  gitlab.com and codeberg.org are known, and any other host is `{:unknown, host}`
  (D-forge-hint-order). The port plays no part in detection.
  """
  @spec detect(String.t(), hint()) :: {:ok, flavour()} | {:error, forge_error()}
  def detect(remote_url, hint) when hint in [nil, :gitea, :forgejo, :github, :gitlab] do
    with {:ok, repo} <- parse_remote(remote_url) do
      {:ok, flavour_of(hint, repo.host)}
    end
  end

  defp flavour_of(nil, host), do: Map.get(@known_hosts, host, {:unknown, host})
  defp flavour_of(hint, _host), do: hint

  defp parse_url(url) do
    case Regex.run(~r{^(https?|ssh)://(?:[^@/]*@)?([^:/?#@]+)(?::([0-9]+))?/([^?#]*)$}, url) do
      [_all, scheme, host, port, path] -> build(scheme, host, port, path)
      nil -> rejected()
    end
  end

  defp parse_scp(url) do
    case Regex.run(~r{^(?:[^@/:]+@)?([^:/?#]+):([^:?#]+)$}, url) do
      [_all, host, path] -> build("scp", host, "", path)
      nil -> rejected()
    end
  end

  defp build(scheme, host, port, path) do
    with {:ok, owner, name} <- owner_and_name(path),
         {:ok, port} <- port_number(port) do
      {:ok,
       %ForgeRepo{
         host: String.downcase(host),
         port: keep_port(scheme, port),
         owner: owner,
         name: name
       }}
    end
  end

  # The owner is every segment before the last, so GitLab subgroups work (D-forge-owner).
  defp owner_and_name(path) do
    segments = path |> String.trim_trailing("/") |> String.split("/")
    [last | owner_rev] = Enum.reverse(segments)
    name = String.replace_suffix(last, ".git", "")
    owner = owner_rev |> Enum.reverse() |> Enum.join("/")

    if owner_rev != [] and name != "" and Enum.all?(segments, &(&1 != "")) do
      {:ok, owner, name}
    else
      rejected()
    end
  end

  # An absent port is nil. An explicit port must be 1 to 65535 (D-forge-port).
  defp port_number(""), do: {:ok, nil}

  defp port_number(digits) do
    case String.to_integer(digits) do
      port when port in 1..65_535 -> {:ok, port}
      _out_of_range -> rejected()
    end
  end

  # An ssh port is checked, then dropped, so ForgeRepo.port is nil for ssh and scp-like.
  defp keep_port(scheme, _port) when scheme in ["ssh", "scp"], do: nil
  defp keep_port(_scheme, port), do: port

  defp rejected, do: {:error, {:usage, "not a remote URL this build understands"}}
end
