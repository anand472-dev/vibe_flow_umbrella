defmodule Vf.Flow.FaultRules do
  @moduledoc """
  The rules that `Vf.Flow.FaultyBackend` applies, for the tests that stop a verb at one git call. A rule
  is a function of the callback name and its arguments, and returns `:pass` for a call it leaves alone.
  Each function here fails one kind of call.
  """

  @injected {:failed, 1, "injected"}

  @doc "Fails `run/2` when its git arguments begin with `prefix`, with the status of a failed git call."
  @spec run_status(list(String.t())) :: (atom(), list() -> term())
  def run_status(prefix) do
    fn
      :run, [_handle, args] ->
        if starts_with?(args, prefix),
          do: {:return, {:ok, %{status: 128, stdout: "", stderr: "injected"}}},
          else: :pass

      _fun, _args ->
        :pass
    end
  end

  @doc "Fails `run/2` when its git arguments begin with `prefix`, with an error that git did not run."
  @spec run_error(list(String.t())) :: (atom(), list() -> term())
  def run_error(prefix) do
    fn
      :run, [_handle, args] ->
        if starts_with?(args, prefix), do: {:return, {:error, {:spawn, "injected"}}}, else: :pass

      _fun, _args ->
        :pass
    end
  end

  @doc "Fails the config write of a key that ends with `suffix`."
  @spec config_set(String.t()) :: (atom(), list() -> term())
  def config_set(suffix) do
    fn
      :config_set, [_handle, key, _value] ->
        if String.ends_with?(key, suffix), do: {:return, {:error, @injected}}, else: :pass

      _fun, _args ->
        :pass
    end
  end

  @doc "Fails the read of the local branch named by `pattern` (the ref it looks up), and no other read."
  @spec ref_read(String.t()) :: (atom(), list() -> term())
  def ref_read(pattern) do
    fn
      :refs, [_handle, ^pattern] -> {:return, {:error, @injected}}
      _fun, _args -> :pass
    end
  end

  @doc "Fails every call of the callback `fun`, with any arguments."
  @spec callback(atom()) :: (atom(), list() -> term())
  def callback(fun) do
    fn
      ^fun, _args -> {:return, {:error, @injected}}
      _other, _args -> :pass
    end
  end

  defp starts_with?(args, prefix), do: Enum.take(args, length(prefix)) == prefix
end
