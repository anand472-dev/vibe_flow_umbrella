defmodule Vf.TestMock.FakeGitHub do
  @moduledoc """
  An in-memory GitHub for the route tests of `vf integrate` and `vf publish`. It answers the
  endpoints of `Vf.Forge.GitHub` in the shape of `Vf.Forge.Api.request/3`: `{:ok, status, body}`
  or `{:error, failure}`. It is test only, and nothing in production uses it.

  `start/0` returns an Agent that holds the state. `install/1` sets the fake as the HTTP layer of
  the `vf_repo` application environment (`:forge_http`), and `uninstall/0` removes it. A test
  seeds the releases, the pull requests and the reviews, and reads back what the code did: the
  requests, the assets and the pull requests.

  Like GitHub, the fake refuses a second asset of the same name with `422`. An adapter must delete
  the old asset first, which is what the replacement of `upload_asset/4` does.
  """

  @doc "Starts an empty fake GitHub and returns its pid."
  @spec start() :: pid()
  def start do
    {:ok, pid} =
      Agent.start(fn ->
        %{next: 1, releases: %{}, assets: %{}, pulls: %{}, reviews: %{}, requests: []}
      end)

    pid
  end

  @doc "Stops a fake GitHub."
  @spec stop(pid()) :: :ok
  def stop(pid), do: Agent.stop(pid)

  @doc "Sets the fake as the HTTP layer of `vf_repo`, for the calls that follow in this VM."
  @spec install(pid()) :: :ok
  def install(pid) do
    Application.put_env(:vf_repo, :forge_http, fn method, url, opts ->
      handle(pid, method, url, opts)
    end)
  end

  @doc "Removes the fake, so `vf_repo` uses `Vf.Forge.Api` again."
  @spec uninstall() :: :ok
  def uninstall, do: Application.delete_env(:vf_repo, :forge_http)

  @doc "Adds a release for `tag` and returns its id."
  @spec put_release(pid(), String.t()) :: pos_integer()
  def put_release(pid, tag) do
    Agent.get_and_update(pid, fn state ->
      {id, state} = allocate(state)
      {id, %{state | releases: Map.put(state.releases, tag, id)}}
    end)
  end

  @doc "Adds a pull request from `head` into `base` and returns its number."
  @spec put_pull(pid(), String.t(), String.t(), String.t()) :: pos_integer()
  def put_pull(pid, head, base, pull_state \\ "open") do
    Agent.get_and_update(pid, fn state ->
      {number, state} = allocate(state)
      pull = %{"number" => number, "head" => head, "base" => base, "state" => pull_state}
      {number, %{state | pulls: Map.put(state.pulls, number, pull)}}
    end)
  end

  @doc "Adds a review of pull request `number` by `login`, in `review_state` (for example `APPROVED`)."
  @spec put_review(pid(), pos_integer(), String.t(), String.t()) :: :ok
  def put_review(pid, number, login, review_state) do
    review = %{"user" => %{"login" => login}, "state" => review_state}

    Agent.update(pid, fn state ->
      %{state | reviews: Map.update(state.reviews, number, [review], &(&1 ++ [review]))}
    end)
  end

  @doc "Returns the state of pull request `number`, or nil when there is none."
  @spec pull_state(pid(), pos_integer()) :: String.t() | nil
  def pull_state(pid, number) do
    Agent.get(pid, fn state -> get_in(state.pulls, [number, "state"]) end)
  end

  @doc "Returns the requests the fake has answered, as `{method, url}`, in order."
  @spec requests(pid()) :: [{String.t(), String.t()}]
  def requests(pid), do: Agent.get(pid, &Enum.reverse(&1.requests))

  @doc "Returns the names of the assets of the release for `tag`, sorted."
  @spec assets(pid(), String.t()) :: [String.t()]
  def assets(pid, tag) do
    Agent.get(pid, fn state ->
      case Map.fetch(state.releases, tag) do
        {:ok, release} ->
          state.assets
          |> Map.values()
          |> Enum.filter(&(&1.release == release))
          |> Enum.map(& &1.name)
          |> Enum.sort()

        :error ->
          []
      end
    end)
  end

  @doc "Returns the bytes of the asset `name` of the release for `tag`, or nil when there is none."
  @spec asset(pid(), String.t(), String.t()) :: binary() | nil
  def asset(pid, tag, name) do
    Agent.get(pid, fn state ->
      with {:ok, release} <- Map.fetch(state.releases, tag),
           [%{bytes: bytes}] <-
             Enum.filter(Map.values(state.assets), &(&1.release == release and &1.name == name)) do
        bytes
      else
        _absent -> nil
      end
    end)
  end

  @doc "Answers one request. The HTTP layer calls this with the method, the URL and the options."
  @spec handle(pid(), atom(), String.t(), keyword()) :: {:ok, pos_integer(), String.t()}
  def handle(pid, method, url, opts) do
    Agent.update(pid, &%{&1 | requests: [{method_name(method), url} | &1.requests]})

    uri = URI.parse(url)
    segments = String.split(uri.path || "", "/", trim: true)
    query = URI.decode_query(uri.query || "")

    route(pid, method_name(method), segments, query, Keyword.get(opts, :body, ""))
  end

  defp method_name(method), do: method |> Atom.to_string() |> String.upcase()

  defp route(pid, method, ["repos", _owner, _name | rest], query, body) do
    repo_route(pid, method, rest, query, body)
  end

  defp route(_pid, _method, _segments, _query, _body), do: not_found()

  defp repo_route(pid, "GET", ["releases", "tags", tag], _query, _body) do
    tag = URI.decode(tag)

    case Agent.get(pid, &Map.get(&1.releases, tag)) do
      nil -> not_found()
      id -> {:ok, 200, JSON.encode!(%{"id" => id, "tag_name" => tag})}
    end
  end

  defp repo_route(pid, "POST", ["releases"], _query, body) do
    %{"tag_name" => tag} = JSON.decode!(body)

    Agent.get_and_update(pid, fn state ->
      if Map.has_key?(state.releases, tag) do
        {{:ok, 422, "Validation Failed"}, state}
      else
        {id, state} = allocate(state)
        reply = {:ok, 201, JSON.encode!(%{"id" => id, "tag_name" => tag})}
        {reply, %{state | releases: Map.put(state.releases, tag, id)}}
      end
    end)
  end

  defp repo_route(pid, "DELETE", ["releases", "assets", asset_id], _query, _body) do
    id = String.to_integer(asset_id)

    Agent.get_and_update(pid, fn state ->
      if Map.has_key?(state.assets, id) do
        {{:ok, 204, ""}, %{state | assets: Map.delete(state.assets, id)}}
      else
        {not_found(), state}
      end
    end)
  end

  defp repo_route(pid, "GET", ["releases", release_id, "assets"], _query, _body) do
    release = String.to_integer(release_id)

    assets =
      Agent.get(pid, fn state ->
        for {id, %{release: ^release, name: name}} <- state.assets,
            do: %{"id" => id, "name" => name}
      end)

    {:ok, 200, JSON.encode!(assets)}
  end

  defp repo_route(pid, "POST", ["releases", release_id, "assets"], %{"name" => name}, bytes) do
    release = String.to_integer(release_id)

    Agent.get_and_update(pid, fn state ->
      cond do
        not Enum.any?(state.releases, fn {_tag, id} -> id == release end) ->
          {not_found(), state}

        Enum.any?(state.assets, fn {_id, asset} ->
          asset.release == release and asset.name == name
        end) ->
          {{:ok, 422, "already_exists"}, state}

        true ->
          {id, state} = allocate(state)
          asset = %{release: release, name: name, bytes: bytes}

          {{:ok, 201, JSON.encode!(%{"id" => id, "name" => name})},
           %{state | assets: Map.put(state.assets, id, asset)}}
      end
    end)
  end

  defp repo_route(pid, "GET", ["pulls"], query, _body) do
    branch = query |> Map.get("head", "") |> String.split(":", parts: 2) |> List.last()
    base = Map.get(query, "base")

    pulls =
      Agent.get(pid, fn state ->
        for {_number, pull} <- state.pulls,
            pull["state"] == "open" and pull["head"] == branch and pull["base"] == base,
            do: pull
      end)

    {:ok, 200, JSON.encode!(pulls)}
  end

  defp repo_route(pid, "POST", ["pulls"], _query, body) do
    %{"head" => head, "base" => base} = JSON.decode!(body)

    Agent.get_and_update(pid, fn state ->
      duplicate? =
        Enum.any?(state.pulls, fn {_n, pull} ->
          pull["state"] == "open" and pull["head"] == head and pull["base"] == base
        end)

      if duplicate? do
        {{:ok, 422, "A pull request already exists"}, state}
      else
        {number, state} = allocate(state)
        pull = %{"number" => number, "head" => head, "base" => base, "state" => "open"}
        {{:ok, 201, JSON.encode!(pull)}, %{state | pulls: Map.put(state.pulls, number, pull)}}
      end
    end)
  end

  defp repo_route(pid, "GET", ["pulls", number], _query, _body) do
    case Agent.get(pid, &Map.get(&1.pulls, String.to_integer(number))) do
      nil -> not_found()
      pull -> {:ok, 200, JSON.encode!(pull)}
    end
  end

  defp repo_route(pid, "GET", ["pulls", number, "reviews"], _query, _body) do
    reviews = Agent.get(pid, &Map.get(&1.reviews, String.to_integer(number), []))
    {:ok, 200, JSON.encode!(reviews)}
  end

  defp repo_route(_pid, _method, _rest, _query, _body), do: not_found()

  defp allocate(state), do: {state.next, %{state | next: state.next + 1}}

  defp not_found, do: {:ok, 404, "Not Found"}
end
