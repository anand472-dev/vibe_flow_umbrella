defmodule Vf.Git.CLITest do
  use ExUnit.Case, async: true
  alias Vf.TestRepo.Tmp

  alias Vf.Git.{Backend, CLI}

  @message "the cli git backend is not built in this build"

  test "the stub implements every callback of the behaviour" do
    # function_exported? is false until the module is loaded, and tests load modules lazily.
    {:module, CLI} = Code.ensure_loaded(CLI)

    for {name, arity} <- Backend.behaviour_info(:callbacks) do
      assert function_exported?(CLI, name, arity), "#{name}/#{arity}"
    end
  end

  test "every callback refuses with not_available" do
    handle = Backend.handle(Tmp.dir("not-a-repository"))

    results = [
      CLI.status(handle),
      CLI.root(handle),
      CLI.head(handle),
      CLI.ref_tip(handle, "HEAD"),
      CLI.config_list(handle, "^vf\\."),
      CLI.show_file(handle, "HEAD", ".vibeflow.json"),
      CLI.ref_tx(handle),
      CLI.ref_update(:tx, "refs/vf/a", "0123", :absent),
      CLI.ref_delete(:tx, "refs/vf/a", "0123"),
      CLI.ref_commit(:tx, "vf: message"),
      CLI.notes_read(handle, "refs/notes/vibeflow", "HEAD"),
      CLI.notes_list(handle, "refs/notes/vibeflow"),
      CLI.patch_id(handle, "HEAD"),
      CLI.notes_add(handle, "refs/notes/vibeflow", "HEAD", "text"),
      CLI.init(handle, "main"),
      CLI.clone(handle, "https://example.invalid/repo.git", "not-a-clone"),
      CLI.switch(handle, "dev"),
      CLI.merge_ff(handle, "refs/remotes/origin/dev"),
      CLI.add(handle, ["a.txt"]),
      CLI.unstage(handle, ["a.txt"]),
      CLI.commit(handle, "vf: message", false),
      CLI.detach(handle, "HEAD"),
      CLI.cherry_pick(handle, "HEAD"),
      CLI.config_get(handle, "vf.key"),
      CLI.config_set(handle, "vf.key", "value"),
      CLI.refs(handle, "refs/heads/"),
      CLI.reflog(handle, "HEAD", nil),
      CLI.log_range(handle, ["HEAD"], []),
      CLI.numstat(handle, "HEAD"),
      CLI.is_ancestor(handle, "HEAD", "HEAD"),
      CLI.worktrees(handle),
      CLI.commit_index(handle, nil, "vf: message"),
      CLI.commit_index_signed(handle, nil, "vf: message", ["--no-gpg-sign"]),
      CLI.commit_signature(handle, "HEAD"),
      CLI.index_tree(handle),
      CLI.worktree_tree(handle, Tmp.dir("scratch-index")),
      CLI.run(handle, ["status"]),
      CLI.fetch(handle, "origin"),
      CLI.rebase_start(handle, "HEAD"),
      CLI.rebase_continue(handle),
      CLI.rebase_abort(handle),
      CLI.tag_create(handle, "vf_cli-v0.1.0", "vf_cli 0.1.0")
    ]

    for result <- results do
      assert {:error, {:not_available, @message}} = result
    end
  end
end
