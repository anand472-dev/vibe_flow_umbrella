defmodule Vf.InterfaceTest do
  use ExUnit.Case, async: true

  alias Vf.Pipeline.Cx

  # IF-1: each behaviour exports exactly these callbacks (vf_interface §4 to §10).
  @callbacks %{
    Vf.Git.Backend => [
      status: 1,
      root: 1,
      head: 1,
      ref_tip: 2,
      config_list: 2,
      show_file: 3,
      ref_tx: 1,
      ref_update: 4,
      ref_delete: 3,
      ref_commit: 2,
      notes_read: 3,
      notes_list: 2,
      patch_id: 2,
      notes_add: 4,
      init: 2,
      clone: 3,
      switch: 2,
      add: 2,
      unstage: 2,
      commit: 3,
      detach: 2,
      cherry_pick: 2,
      config_get: 2,
      config_set: 3,
      refs: 2,
      reflog: 3,
      log_range: 3,
      numstat: 2,
      is_ancestor: 3,
      worktrees: 1,
      commit_index: 3,
      commit_index_signed: 4,
      commit_signature: 2,
      index_tree: 1,
      worktree_tree: 2,
      run: 2,
      fetch: 2,
      rebase_start: 2,
      rebase_continue: 1,
      rebase_abort: 1,
      merge_ff: 2,
      tag_create: 3
    ],
    Vf.Forge => [
      flavour: 1,
      repo: 1,
      release_exists: 2,
      release_by_tag: 2,
      create_release: 3,
      upload_asset: 4,
      protected_branches: 1,
      notes_fetch_refspec: 1,
      capabilities: 1,
      create_pr: 4,
      pr_state: 2
    ],
    Vf.Commit.Agent => [name: 0, binary: 0, min_version: 0, build: 1, parse: 1, needs_pty: 0],
    Vf.Delivery.Sink => [kind: 1, key: 1, send: 2],
    Vf.Pipeline.Action => [name: 0, needs: 0, mutation: 0, preflight: 1, act: 1],
    Vf.Transport => [name: 1, send: 2]
  }

  # IF-3: each struct has exactly these fields.
  @fields %{
    Vf.Git.RefInfo => [:name, :oid],
    Vf.Git.ReflogEntry => [:oid, :selector, :message],
    Vf.Git.CommitInfo => [:oid, :subject],
    Vf.Git.NumstatRow => [:path, :added, :deleted],
    Vf.Forge.ForgeRepo => [:host, :port, :owner, :name],
    Vf.Forge.Capabilities => [:releases, :assets, :protected_branches],
    Vf.Commit.Agent.Prompt => [:subject_max, :body_wrap, :style, :files, :diff],
    Vf.Commit.Agent.FileFact => [:path, :added, :deleted, :status],
    Vf.Commit.Agent.CommandSpec => [:argv, :stdin, :output_file, :timeout],
    Vf.Commit.Agent.RawOutput => [:stdout, :stderr, :exit, :output_file],
    Vf.Pipeline.Cx => [:event_id, :repo, :policy, :actor, :env, :cwd, :argv, :output, :emitted],
    Vf.Transport.Ack => [:id, :status, :reason]
  }

  # Modules that a behaviour module must never reach: I/O, processes, and the OS.
  @forbidden_remote [
    File,
    IO,
    System,
    Port,
    Task,
    Agent,
    GenServer,
    Process,
    Supervisor,
    Registry,
    Application,
    :file,
    :io,
    :os,
    :gen_tcp,
    :gen_udp,
    :inet,
    :httpc,
    :ssl
  ]

  defp app_modules do
    {:ok, modules} = :application.get_key(:vf_interface, :modules)
    modules
  end

  # Every behaviour module of this app, found from the app itself, so that a new one is checked.
  defp behaviours do
    for module <- app_modules(),
        Code.ensure_loaded?(module),
        function_exported?(module, :behaviour_info, 1),
        do: module
  end

  defp callbacks(module) do
    {:ok, specs} = Code.Typespec.fetch_callbacks(module)
    specs
  end

  # Every remote call {module, function} in a module's abstract code. The object code
  # comes from the code path, so the check also works when coverage has recompiled a module.
  defp remote_calls(module) do
    {^module, binary, _file} = :code.get_object_code(module)

    {:ok, {^module, [abstract_code: {:raw_abstract_v1, forms}]}} =
      :beam_lib.chunks(binary, [:abstract_code])

    collect_calls(forms, [])
  end

  defp collect_calls({:call, _, {:remote, _, {:atom, _, m}, {:atom, _, f}}, args}, acc) do
    collect_calls(args, [{m, f} | acc])
  end

  defp collect_calls(term, acc) when is_tuple(term),
    do: term |> Tuple.to_list() |> collect_calls(acc)

  defp collect_calls(list, acc) when is_list(list),
    do: Enum.reduce(list, acc, &collect_calls/2)

  defp collect_calls(_other, acc), do: acc

  # Every remote type {module, type} named in a module's callback specs.
  defp remote_types(term, acc) when is_tuple(term) do
    acc =
      case term do
        {:remote_type, _, [{:atom, _, m}, {:atom, _, t}, _args]} -> [{m, t} | acc]
        _other -> acc
      end

    term |> Tuple.to_list() |> remote_types(acc)
  end

  defp remote_types(list, acc) when is_list(list), do: Enum.reduce(list, acc, &remote_types/2)
  defp remote_types(_other, acc), do: acc

  defp defined_types(module) do
    {:ok, types} = Code.Typespec.fetch_types(module)
    for {_kind, {name, _ast, _args}} <- types, do: name
  end

  test "IF-1: each behaviour declares exactly the expected callbacks, and no other behaviour exists" do
    assert Enum.sort(behaviours()) == Enum.sort(Map.keys(@callbacks))

    for {module, expected} <- @callbacks do
      assert Enum.sort(module.behaviour_info(:callbacks)) == Enum.sort(expected),
             "callbacks differ for #{inspect(module)}"
    end
  end

  test "IF-2: protected_branches/1 is the only optional callback, and it is the forge's" do
    assert Vf.Forge.behaviour_info(:optional_callbacks) == [protected_branches: 1]

    for module <- [
          Vf.Git.Backend,
          Vf.Commit.Agent,
          Vf.Delivery.Sink,
          Vf.Pipeline.Action,
          Vf.Transport
        ] do
      assert module.behaviour_info(:optional_callbacks) == [], inspect(module)
    end
  end

  test "IF-3: each struct has exactly the fields listed" do
    for {module, fields} <- @fields do
      actual = module |> struct() |> Map.keys() |> List.delete(:__struct__) |> Enum.sort()

      assert actual == Enum.sort(fields), "fields differ for #{inspect(module)}"
    end
  end

  test "IF-3: Vf.Pipeline.Cx starts with an empty emitted list" do
    assert %Vf.Pipeline.Cx{emitted: []} = %Vf.Pipeline.Cx{}
  end

  test "Vf.Pipeline.Cx.say/2 adds its text to the output, in order" do
    cx = %Cx{} |> Cx.say("one\n") |> Cx.say(["two", "\n"])
    assert IO.iodata_to_binary(cx.output) == "one\ntwo\n"
  end

  test "IF-3: Vf.Transport.Ack carries id, status and reason" do
    ack = %Vf.Transport.Ack{id: "b1", status: :accepted, reason: nil}
    assert {ack.id, ack.status, ack.reason} == {"b1", :accepted, nil}
  end

  test "IF-4: the app has no runtime dependency" do
    deps = Mix.Project.config()[:deps] || []

    for dep <- deps do
      opts = dep |> Tuple.to_list() |> List.last()
      assert Keyword.get(opts, :runtime) == false, "#{elem(dep, 0)} is a runtime dependency"
    end
  end

  test "IF-4: no call from the app reaches another app, a process, or I/O" do
    modules = app_modules()

    for module <- modules, {m, f} <- remote_calls(module) do
      own_app? = m in modules
      vf? = String.starts_with?(Atom.to_string(m), "Elixir.Vf.")

      refute vf? and not own_app?, "#{inspect(module)} calls #{inspect(m)}.#{f} in another app"
      refute m in @forbidden_remote, "#{inspect(module)} calls #{inspect(m)}.#{f}"

      refute m == :erlang and f in [:spawn, :spawn_link, :spawn_monitor, :send],
             "#{inspect(module)} starts a process"
    end
  end

  test "IF-5: every Vf type named in a callback is defined in this app" do
    modules = app_modules()

    for behaviour <- behaviours(), {_name, spec} <- callbacks(behaviour) do
      for {m, t} <- remote_types(spec, []),
          String.starts_with?(Atom.to_string(m), "Elixir.Vf.") do
        assert m in modules,
               "#{inspect(behaviour)} names #{inspect(m)}.#{t}, which is not in this app"

        assert t in defined_types(m), "#{inspect(m)} does not define #{t}"
      end
    end
  end

  test "IF-7: no module of this app defines the branch flow or names it in a callback" do
    for module <- app_modules() do
      refute Atom.to_string(module) =~ ~r/Flow|Branch/,
             "#{inspect(module)} is a branch-flow module"
    end

    for behaviour <- behaviours(), {{name, _arity}, _spec} <- callbacks(behaviour) do
      refute Atom.to_string(name) =~ ~r/^(flow|branch)/,
             "#{inspect(behaviour)}.#{name} names the flow"
    end
  end
end
