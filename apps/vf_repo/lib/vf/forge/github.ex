defmodule Vf.Forge.GitHub do
  @moduledoc """
  The GitHub forge adapter (C16 `vf_github`). It serves the `github` flavour over the api
  transport: one request per call, made through `Vf.Forge.Api` (`:httpc`).

  The endpoints are the table of C16-vf_github: create a release, get a release by its tag,
  upload an asset (a same-name asset is deleted first), and the auth probe. The review calls
  (`create_pr/4` and `pr_state/2`) use the pull request endpoints. Protected branches are
  unsupported (V2). The CLI transport is not built, so `open/4` refuses every transport but
  `api`: `cli/0` only names the `gh` binary that the stub used.

  Only `github.com` is built. A repository on another host, or an owner that is a path, is
  refused when the handle is opened.

  The token is the value the caller passes to `open/4`. The caller reads it from the variable
  that `forge.token_env` names, and the adapter reads no environment. It is held in the handle
  and sent only as the bearer header of a request. The handle's `inspect` omits it, and no error
  message carries it (F-I3, AD-9).

  The HTTP layer has the shape of `Vf.Forge.Api.request/3`. It is that function, unless the
  `:forge_http` key of the `vf_repo` application environment names another one. That key is
  the seam the route tests use to fake GitHub.
  """

  @behaviour Vf.Forge

  alias Vf.Forge.{Api, Capabilities, ForgeRepo}

  @api_host "https://api.github.com"
  @uploads_host "https://uploads.github.com"
  @refspec "+refs/notes/vibeflow:refs/notes/vibeflow"
  @default_token_env "VF_FORGE_TOKEN"

  @derive {Inspect, except: [:token]}
  defstruct [:repo, :token, :token_env, :http]

  @type t :: %__MODULE__{
          repo: ForgeRepo.t(),
          token: String.t(),
          token_env: String.t(),
          http: (atom(), String.t(), keyword() -> term())
        }

  @doc "Returns the flavour this adapter serves."
  @spec flavour() :: :github
  def flavour, do: :github

  @doc "Returns the forge CLI this adapter names, and its minimum version."
  @spec cli() :: {String.t(), String.t()}
  def cli, do: {"gh", "2.93.0"}

  @doc """
  Opens a handle on a GitHub repository, over the api transport. `token` is the value that the
  caller read from its variable, and a `nil` or empty token is an auth error. `options` takes
  `:token_env`, the name of that variable (default `VF_FORGE_TOKEN`), which the error names. The
  adapter reads no environment.
  """
  @spec open(ForgeRepo.t(), Vf.Forge.transport(), String.t() | nil, keyword()) ::
          {:ok, Vf.Forge.handle()} | {:error, Vf.Forge.forge_error()}
  def open(%ForgeRepo{} = repo, :api, token, options) do
    token_env = Keyword.get(options, :token_env, @default_token_env)

    with :ok <- check_repo(repo) do
      if is_binary(token) and token != "" do
        state = %__MODULE__{repo: repo, token: token, token_env: token_env, http: http()}
        {:ok, {__MODULE__, state}}
      else
        {:error, {:auth, "no forge token: set #{token_env}"}}
      end
    end
  end

  def open(_repo, transport, _token, _options),
    do:
      {:error,
       {:not_available, "the #{transport} transport is not built for github in this build"}}

  @doc """
  Checks the auth of the token, with `GET /user`. A 200 is `:ok`. A refused token is an auth
  error, and any other status is a transport error. The probe is the one request the doctor
  makes, so it runs even when no repository is in use.
  """
  @spec auth_probe(t(), String.t()) :: :ok | {:error, Vf.Forge.forge_error()}
  def auth_probe(%__MODULE__{http: http, token_env: token_env}, token) do
    case http.(:get, @api_host <> "/user", token: token, token_env: token_env) do
      {:ok, 200, _body} -> :ok
      {:ok, status, _body} -> status_error(status)
      {:error, _failure} = error -> error
    end
  end

  @impl true
  def flavour(_state), do: :github

  @impl true
  def repo(%__MODULE__{repo: repo}), do: repo

  @impl true
  def notes_fetch_refspec(_state), do: @refspec

  @impl true
  def capabilities(_state) do
    %Capabilities{releases: true, assets: true, protected_branches: false}
  end

  @impl true
  def protected_branches(_state) do
    {:error, {:unsupported, "protected branches are not built for github in this build"}}
  end

  @impl true
  def release_exists(state, tag) do
    case fetch_release(state, tag) do
      {:ok, _release} -> {:ok, true}
      :absent -> {:ok, false}
      {:error, _reason} = error -> error
    end
  end

  @impl true
  def release_by_tag(state, tag) do
    case fetch_release(state, tag) do
      {:ok, release} -> {:ok, release}
      :absent -> {:error, {:usage, "no release for #{tag}"}}
      {:error, _reason} = error -> error
    end
  end

  @impl true
  def create_release(state, tag, notes) do
    body = JSON.encode!(%{tag_name: tag, name: tag, body: notes})

    case send_request(state, :post, api(state, "/releases"), body: body) do
      {:ok, 201, reply} ->
        release_ref(reply, tag)

      {:ok, 422, _body} ->
        {:error, {:usage, "the forge refused a release for #{tag}: it may already exist"}}

      {:ok, status, _body} ->
        status_error(status)

      {:error, _failure} = error ->
        error
    end
  end

  @impl true
  def upload_asset(state, %{id: release_id}, name, bytes) do
    with :ok <- remove_same_name(state, release_id, name) do
      upload(state, release_id, name, bytes)
    end
  end

  @impl true
  def create_pr(state, source, target, title) do
    body = JSON.encode!(%{title: title, head: source, base: target})

    case send_request(state, :post, api(state, "/pulls"), body: body) do
      {:ok, 201, reply} ->
        with {:ok, pull} <- decode_object(reply), do: pull_ref(pull, source, target)

      {:ok, 422, _body} ->
        find_pr(state, source, target)

      {:ok, status, _body} ->
        status_error(status)

      {:error, _failure} = error ->
        error
    end
  end

  @impl true
  def pr_state(state, %{id: number}) do
    case send_request(state, :get, api(state, "/pulls/#{number}")) do
      {:ok, 200, body} ->
        with {:ok, pull} <- decode_object(body), do: pull_state(state, number, pull)

      {:ok, 404, _body} ->
        {:error, {:usage, "no review request #{number}"}}

      {:ok, status, _body} ->
        status_error(status)

      {:error, _failure} = error ->
        error
    end
  end

  defp check_repo(%ForgeRepo{host: "github.com", owner: owner}) do
    if String.contains?(owner, "/"),
      do: {:error, {:usage, "not a github repository: the owner is one name, not a path"}},
      else: :ok
  end

  defp check_repo(_repo),
    do: {:error, {:unsupported, "only github.com is built for github in this build"}}

  defp http, do: Application.get_env(:vf_repo, :forge_http, &Api.request/3)

  defp send_request(
         %__MODULE__{http: http, token: token, token_env: token_env},
         method,
         url,
         opts \\ []
       ) do
    http.(method, url, Keyword.merge([token: token, token_env: token_env], opts))
  end

  defp api(%__MODULE__{repo: repo}, path), do: @api_host <> repo_path(repo) <> path

  defp repo_path(%ForgeRepo{owner: owner, name: name}),
    do: "/repos/" <> segment(owner) <> "/" <> segment(name)

  defp segment(value), do: URI.encode(value, &URI.char_unreserved?/1)

  defp fetch_release(state, tag) do
    case send_request(state, :get, api(state, "/releases/tags/" <> segment(tag))) do
      {:ok, 200, body} -> release_ref(body, tag)
      {:ok, 404, _body} -> :absent
      {:ok, status, _body} -> status_error(status)
      {:error, _failure} = error -> error
    end
  end

  defp release_ref(body, tag) do
    with {:ok, object} <- decode_object(body), do: release_from(object, tag)
  end

  defp release_from(%{"id" => id}, tag), do: {:ok, %{id: id, tag: tag}}
  defp release_from(_object, _tag), do: malformed()

  defp remove_same_name(state, release_id, name) do
    case send_request(state, :get, api(state, "/releases/#{release_id}/assets?per_page=100")) do
      {:ok, 200, body} ->
        with {:ok, assets} <- decode_list(body), do: delete_named(state, assets, name)

      {:ok, status, _body} ->
        status_error(status)

      {:error, _failure} = error ->
        error
    end
  end

  defp delete_named(state, assets, name) do
    assets
    |> Enum.filter(&(&1["name"] == name))
    |> Enum.reduce_while(:ok, fn asset, :ok ->
      case delete_asset(state, asset) do
        :ok -> {:cont, :ok}
        {:error, _failure} = error -> {:halt, error}
      end
    end)
  end

  defp delete_asset(state, %{"id" => id}) do
    case send_request(state, :delete, api(state, "/releases/assets/#{id}")) do
      {:ok, 204, _body} -> :ok
      {:ok, status, _body} -> status_error(status)
      {:error, _failure} = error -> error
    end
  end

  defp upload(state, release_id, name, bytes) do
    url =
      @uploads_host <>
        repo_path(state.repo) <>
        "/releases/#{release_id}/assets?name=" <> segment(name)

    payload = if is_binary(bytes), do: bytes, else: Enum.into(bytes, "")

    case send_request(state, :post, url, body: payload, content_type: "application/octet-stream") do
      {:ok, 201, _body} -> {:ok, :ok}
      {:ok, status, _body} -> status_error(status)
      {:error, _failure} = error -> error
    end
  end

  defp find_pr(state, source, target) do
    query =
      URI.encode_query(%{state: "open", head: state.repo.owner <> ":" <> source, base: target})

    case send_request(state, :get, api(state, "/pulls?" <> query)) do
      {:ok, 200, body} ->
        with {:ok, pulls} <- decode_list(body), do: first_pull(pulls, source, target)

      {:ok, status, _body} ->
        status_error(status)

      {:error, _failure} = error ->
        error
    end
  end

  defp first_pull([pull | _rest], source, target), do: pull_ref(pull, source, target)

  defp first_pull([], source, target),
    do: {:error, {:usage, "the forge refused the review request from #{source} into #{target}"}}

  defp pull_ref(%{"number" => number}, source, target),
    do: {:ok, %{id: number, source: source, target: target}}

  defp pull_ref(_pull, _source, _target), do: malformed()

  defp pull_state(_state, _number, %{"state" => "closed"}), do: {:ok, :closed}

  defp pull_state(state, number, _open) do
    case send_request(state, :get, api(state, "/pulls/#{number}/reviews?per_page=100")) do
      {:ok, 200, body} -> with {:ok, reviews} <- decode_list(body), do: {:ok, verdict(reviews)}
      {:ok, status, _body} -> status_error(status)
      {:error, _failure} = error -> error
    end
  end

  # The latest decision of each reviewer counts. A comment does not change it.
  defp verdict(reviews) do
    decisions =
      reviews
      |> Enum.filter(&(&1["state"] in ["APPROVED", "CHANGES_REQUESTED", "DISMISSED"]))
      |> Enum.reduce(%{}, fn review, acc ->
        Map.put(acc, get_in(review, ["user", "login"]), review["state"])
      end)
      |> Map.values()

    cond do
      "CHANGES_REQUESTED" in decisions -> :changes_requested
      "APPROVED" in decisions -> :approved
      true -> :open
    end
  end

  defp decode_object(body) do
    case JSON.decode(body) do
      {:ok, %{} = object} -> {:ok, object}
      _malformed -> malformed()
    end
  end

  defp decode_list(body) do
    case JSON.decode(body) do
      {:ok, list} when is_list(list) -> {:ok, list}
      _malformed -> malformed()
    end
  end

  defp status_error(status), do: {:error, {:transport, "the forge answered #{status}"}}

  defp malformed, do: {:error, {:transport, "the forge sent a reply that vf does not read"}}
end
