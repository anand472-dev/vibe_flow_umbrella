defmodule Vf.TestRepo.TmpTest do
  use ExUnit.Case, async: true

  alias Vf.TestRepo.Tmp

  test "remove takes a root and everything under it, and a root that is gone is fine" do
    root =
      Path.join(
        System.tmp_dir!(),
        "vf-test-remove-#{Base.url_encode64(:crypto.strong_rand_bytes(6), padding: false)}"
      )

    File.mkdir_p!(Path.join(root, "nested"))

    assert Tmp.remove(root) == :ok
    refute File.exists?(root)
    assert Tmp.remove(root) == :ok
  end

  test "a dir is under the run's root, unique, and not created" do
    a = Tmp.dir("status view")
    b = Tmp.dir("status view")

    assert Path.dirname(a) == Tmp.root()
    assert a != b
    assert Path.basename(a) =~ ~r/^status-view-[A-Za-z0-9_-]+$/
    refute File.exists?(a)
  end

  test "the root of the run holds the owner's process id" do
    assert File.dir?(Tmp.root())
    assert File.read!(Path.join(Tmp.root(), "owner")) == List.to_string(:os.getpid())
  end

  test "sweep removes the roots of dead runs, and keeps live and owner-less roots" do
    tag = Base.url_encode64(:crypto.strong_rand_bytes(6), padding: false)
    dead = Path.join(System.tmp_dir!(), "vf-test-dead-#{tag}")
    live = Path.join(System.tmp_dir!(), "vf-test-live-#{tag}")
    bare = Path.join(System.tmp_dir!(), "vf-test-bare-#{tag}")

    on_exit(fn -> Enum.each([dead, live, bare], &File.rm_rf/1) end)

    File.mkdir_p!(dead)
    File.write!(Path.join(dead, "owner"), "999999")
    File.mkdir_p!(live)
    File.write!(Path.join(live, "owner"), List.to_string(:os.getpid()))
    File.mkdir_p!(bare)

    assert Tmp.sweep() == :ok

    refute File.exists?(dead)
    assert File.dir?(live)
    assert File.dir?(bare)
  end
end
