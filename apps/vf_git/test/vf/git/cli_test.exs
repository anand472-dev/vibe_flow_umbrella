defmodule Vf.Git.CLITest do
  use ExUnit.Case, async: true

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
    handle = Backend.handle("/tmp/not-a-repository")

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
      CLI.notes_add(handle, "refs/notes/vibeflow", "HEAD", "text")
    ]

    for result <- results do
      assert {:error, {:not_available, @message}} = result
    end
  end
end
