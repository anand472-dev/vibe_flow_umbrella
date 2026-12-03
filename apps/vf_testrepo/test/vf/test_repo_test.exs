defmodule Vf.TestRepoTest do
  use ExUnit.Case, async: true
  alias Vf.TestRepo.Tmp

  # Each test gets its own directory under the run's root, removed when the VM stops.
  setup context do
    dir = Tmp.dir(context.test)
    File.mkdir_p!(dir)
    %{tmp_dir: dir}
  end

  test "the template is one repository on main, with one commit", _context do
    template = Vf.TestRepo.template()

    assert git(template, ["rev-parse", "--abbrev-ref", "HEAD"]) == "main"
    assert git(template, ["rev-list", "--count", "HEAD"]) == "1"
  end

  test "every caller gets the same template", _context do
    template = Vf.TestRepo.template()

    assert Vf.TestRepo.template() == template
  end

  test "a copy is an independent repository with the template's history", %{tmp_dir: dir} do
    first = Vf.TestRepo.copy(Path.join(dir, "first"))
    second = Vf.TestRepo.copy(Path.join(dir, "second"))

    File.write!(Path.join(first, "x.txt"), "x\n")
    git(first, ["add", "x.txt"])
    git(first, ["commit", "-q", "-m", "x"])

    assert git(first, ["rev-list", "--count", "HEAD"]) == "2"
    assert git(second, ["rev-list", "--count", "HEAD"]) == "1"
    assert git(second, ["rev-parse", "--abbrev-ref", "HEAD"]) == "main"
  end

  test "git! runs git in a directory, and raises when git fails", %{tmp_dir: dir} do
    template = Vf.TestRepo.template()

    assert Vf.TestRepo.git!(template, ["rev-parse", "--abbrev-ref", "HEAD"]) == "main"

    # The tag's directory sits inside the project's repository, so a read there would succeed.
    # An unknown subcommand fails in any directory.
    assert_raise RuntimeError, ~r/failed \(1\)/, fn ->
      Vf.TestRepo.git!(dir, ["not-a-command"])
    end
  end

  test "a copy refuses a destination that exists", %{tmp_dir: dir} do
    assert_raise ArgumentError, fn -> Vf.TestRepo.copy(dir) end
  end

  defp git(dir, args) do
    {out, 0} = System.cmd("git", args, cd: dir, stderr_to_stdout: true)
    String.trim(out)
  end
end
