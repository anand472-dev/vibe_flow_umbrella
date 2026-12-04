defmodule Vf.Release.Publish do
  @moduledoc """
  `vf publish TAG` (design/vf_interface §6.3, the forge target; D-forge-target). For a repository
  whose `release.type` is `forge`, it uploads the files of its `dist/` directory to the forge release
  of TAG, through the forge adapter of `origin` (`Vf.Forge.Access`, the api transport).

  When no release exists for TAG, the step creates it through the adapter's `create_release/3`, with
  the notes `vf release TAG` (D-forge-target). A release that exists is reused. A file replaces the
  asset of the same name (D-upload-replace, in the adapter).

  A failed upload, or a create that the forge refuses, is `publish-failed` (D-upload-failure). It
  exits 1 with the file (or `release TAG`) and the forge's message on standard output, and the
  uploads that landed before it stay. A missing or empty `dist/` exits 2 before any forge request,
  so nothing is created or uploaded.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Config
  alias Vf.Forge
  alias Vf.Forge.{Access, GitHub, Registry, Wrapper}
  alias Vf.Pipeline.{Cx, Repo}

  @default_token_env "VF_FORGE_TOKEN"
  @chunk_bytes 65_536

  @impl true
  def name, do: "publish"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :publish

  @impl true
  def preflight(%Cx{argv: argv, repo: %Repo{} = repo, policy: policy} = cx) do
    with {:ok, _tag} <- tag(argv),
         :ok <- release_type(policy),
         {:ok, _handle} <- open_forge(repo, policy),
         do: {:ok, cx}
  end

  @impl true
  def act(%Cx{argv: argv, repo: %Repo{} = repo, policy: policy} = cx) do
    with {:ok, tag} <- tag(argv),
         :ok <- release_type(policy),
         {:ok, files} <- dist_files(repo.root) do
      case upload(repo, policy, tag, files) do
        {:ok, names} ->
          text = "published #{length(names)} file(s) to #{tag}: #{Enum.join(names, ", ")}\n"
          {:ok, :pass, Cx.say(cx, text)}

        {:failed, name, {_kind, message}} ->
          text = "vf publish: publish-failed: #{name}: #{message}\n"
          {:ok, {:error, :publish_failed}, Cx.say(cx, text)}

        {:error, _error} = error ->
          error
      end
    end
  end

  defp tag(["publish", tag]) do
    if tag == "" or String.starts_with?(tag, "-"),
      do: usage(),
      else: {:ok, tag}
  end

  defp tag(_argv), do: usage()

  defp usage, do: {:error, {:usage, "publish takes one tag: vf publish TAG"}}

  defp release_type(policy) do
    case Config.value(policy, "release.type") do
      {:str, "forge"} ->
        :ok

      _other ->
        {:error, {:refused, "release.type is not forge: there is no forge release to publish to"}}
    end
  end

  # The files of dist/, in name order. A directory in it is not a file, so it is not uploaded.
  defp dist_files(root) do
    dir = Path.join(root, "dist")

    files =
      if File.dir?(dir) do
        dir
        |> File.ls!()
        |> Enum.sort()
        |> Enum.map(&Path.join(dir, &1))
        |> Enum.filter(&File.regular?/1)
      else
        []
      end

    case files do
      [] -> {:error, {:refused, "dist/ has no files to upload"}}
      _files -> {:ok, files}
    end
  end

  defp open_forge(repo, policy) do
    Access.divert("publish", &Config.forge_transport(policy, &1), :upload_asset, %{
      api: fn -> forge_handle(repo, policy) end
    })
  end

  defp upload(repo, policy, tag, files) do
    Access.divert("publish", &Config.forge_transport(policy, &1), :upload_asset, %{
      api: fn -> upload_files(repo, policy, tag, files) end
    })
  end

  defp upload_files(repo, policy, tag, files) do
    with {:ok, {adapter, state}} <- forge_handle(repo, policy),
         {:ok, release} <- release(adapter, state, tag) do
      put_files(adapter, state, release, files)
    end
  end

  defp release(adapter, state, tag) do
    case adapter.release_by_tag(state, tag) do
      {:error, {:usage, _message}} -> create(adapter, state, tag)
      other -> other
    end
  end

  # The notes name the tag, so a release that vf made says where it came from.
  defp create(adapter, state, tag) do
    case adapter.create_release(state, tag, "vf release #{tag}") do
      {:ok, release} -> {:ok, release}
      {:error, failure} -> {:failed, "release #{tag}", failure}
    end
  end

  defp put_files(adapter, state, release, files) do
    files
    |> Enum.reduce_while({:ok, []}, fn path, {:ok, names} ->
      name = Path.basename(path)

      case adapter.upload_asset(state, release, name, File.stream!(path, @chunk_bytes)) do
        {:ok, :ok} -> {:cont, {:ok, [name | names]}}
        {:error, failure} -> {:halt, {:failed, name, failure}}
      end
    end)
    |> case do
      {:ok, names} -> {:ok, Enum.reverse(names)}
      failed -> failed
    end
  end

  defp forge_handle(repo, policy) do
    state = %{path: repo.root, remote: "origin", hint: hint(policy), env: repo.handle.env}
    token_env = token_env(policy)

    with {:ok, url} <- Wrapper.remote_url(state) do
      Registry.open(registry(policy), url, :api, System.get_env(token_env), token_env: token_env)
    end
  end

  defp registry(policy) do
    Registry.with_defaults()
    |> Registry.register(GitHub)
    |> Registry.put_hint(hint(policy))
  end

  # The policy's `forge.flavour` is validated at load, so it always names a flavour.
  defp hint(policy) do
    case Config.value(policy, "forge.flavour") do
      {:str, name} ->
        {:ok, flavour} = Forge.flavour_from_name(name)
        flavour

      nil ->
        nil
    end
  end

  defp token_env(policy) do
    case Config.value(policy, "forge.token_env") do
      {:str, name} -> name
      nil -> @default_token_env
    end
  end
end
