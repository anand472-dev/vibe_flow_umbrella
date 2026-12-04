defmodule Vf.Composite.FaultyBackend do
  @moduledoc """
  A `Vf.Git.Backend` that answers every callback as `Vf.Git.Wrapper` does, unless the handle it is given
  carries a `:fail` rule in its environment. The rule is a function of the callback name and its
  arguments, and returns `:pass`, or `{:return, value}`, which the callback returns in its place.
  """

  @behaviour Vf.Git.Backend

  alias Vf.Git.{Backend, Wrapper}

  for {fun, arity} <- Backend.behaviour_info(:callbacks) do
    args = Macro.generate_arguments(arity, __MODULE__)

    @impl true
    def unquote(fun)(unquote_splicing(args)), do: call(unquote(fun), [unquote_splicing(args)])
  end

  defp call(fun, [first | _rest] = args) do
    case rule_of(first) do
      nil -> apply(Wrapper, fun, args)
      rule -> apply_rule(rule, fun, args)
    end
  end

  defp rule_of(%{env: %{fail: rule}}), do: rule
  defp rule_of(%{handle: handle}), do: rule_of(handle)
  defp rule_of(_other), do: nil

  defp apply_rule(rule, fun, args) do
    case rule.(fun, args) do
      :pass -> apply(Wrapper, fun, args)
      {:return, value} -> value
    end
  end
end
