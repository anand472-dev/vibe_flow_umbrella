defmodule Vf.CLI.FakeForge do
  @moduledoc """
  A forge adapter for the doctor tests. It serves GitHub, names `fakeforge` as its CLI at 1.2.0,
  refuses to open a repository whose owner is `broken`, and answers its auth probe by the token:
  `ok` is accepted, `bad` is refused, `boom` fails in transport, and anything else is not built.
  """

  @doc "The flavour this adapter serves."
  @spec flavour() :: :github
  def flavour, do: :github

  @doc "The forge CLI and its minimum version."
  @spec cli() :: {String.t(), String.t()}
  def cli, do: {"fakeforge", "1.2.0"}

  @doc "Opens a handle, unless the repository is `broken`."
  def open(%{owner: "broken"}, _transport, _token, _options),
    do: {:error, {:transport, "cannot open"}}

  def open(_repo, _transport, _token, _options), do: {:ok, {__MODULE__, :state}}

  @doc "Answers the auth probe by the token."
  def auth_probe(:state, "ok"), do: :ok
  def auth_probe(:state, "bad"), do: {:error, {:auth, "refused"}}
  def auth_probe(:state, "boom"), do: {:error, {:transport, "the request timed out"}}
  def auth_probe(:state, _token), do: {:error, {:not_available, "the auth probe is not built"}}
end
