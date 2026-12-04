defmodule Vf.Delivery.FilesTest do
  use ExUnit.Case, async: true

  alias Vf.Delivery.{Files, Lock, State}
  alias Vf.TestRepo.Tmp

  setup do
    %{dir: Tmp.dir("vf_delivery_files_")}
  end

  describe "append" do
    test "adds each line, and creates the file and its directory", %{dir: dir} do
      path = Path.join([dir, "sinks", "out.ndjson"])

      assert :ok = Files.append(path, ["one", "two"])
      assert :ok = Files.append(path, ["three"])
      assert File.read!(path) == "one\ntwo\nthree\n"
    end

    test "no lines writes nothing, and creates no file", %{dir: dir} do
      path = Path.join([dir, "sinks", "out.ndjson"])

      assert :ok = Files.append(path, [])
      refute File.exists?(path)
    end

    test "a file that cannot be written is an io error", %{dir: dir} do
      File.mkdir_p!(dir)
      blocker = Path.join(dir, "blocker")
      File.write!(blocker, "a file, not a directory")

      assert {:error, {:io, _reason}} = Files.append(Path.join(blocker, "out.ndjson"), ["x"])
    end

    test "a path that is a directory cannot be opened, and that is an io error", %{dir: dir} do
      File.mkdir_p!(dir)

      assert {:error, {:io, :eisdir}} = Files.append(dir, ["x"])
    end
  end

  describe "replace" do
    test "writes the whole document and leaves no temporary file", %{dir: dir} do
      path = Path.join(dir, "doc.json")

      assert :ok = Files.replace(path, "first")
      assert :ok = Files.replace(path, "second")
      assert File.read!(path) == "second"
      refute File.exists?(path <> ".tmp")
    end

    test "a directory that cannot be made is an io error", %{dir: dir} do
      File.mkdir_p!(dir)
      blocker = Path.join(dir, "blocker")
      File.write!(blocker, "x")

      assert {:error, {:io, _reason}} = Files.replace(Path.join(blocker, "doc.json"), "x")
    end

    test "a document path that is a directory cannot be opened, and that is an io error", %{
      dir: dir
    } do
      path = Path.join(dir, "doc.json")
      File.mkdir_p!(path <> ".tmp")

      assert {:error, {:io, :eisdir}} = Files.replace(path, "x")
    end

    test "a rename that fails is an io error", %{dir: dir} do
      path = Path.join(dir, "doc.json")
      File.mkdir_p!(path)

      assert {:error, {:io, _reason}} = Files.replace(path, "x")
    end
  end

  describe "ensure_dir" do
    test "makes the directory and its parents", %{dir: dir} do
      assert :ok = Files.ensure_dir(Path.join(dir, "a/b"))
      assert File.dir?(Path.join(dir, "a/b"))
    end

    test "a path under a file is an io error", %{dir: dir} do
      File.mkdir_p!(dir)
      blocker = Path.join(dir, "blocker")
      File.write!(blocker, "x")

      assert {:error, {:io, _reason}} = Files.ensure_dir(Path.join(blocker, "sub"))
    end
  end

  describe "the flush lock" do
    test "one caller takes it, and a second is held out until it is released", %{dir: dir} do
      assert :ok = Lock.acquire(dir)
      assert Lock.held?(dir)
      assert :held = Lock.acquire(dir)

      assert :ok = Lock.release(dir)
      refute Lock.held?(dir)
      assert :ok = Lock.acquire(dir)
    end

    test "releasing a lock that is not held does nothing", %{dir: dir} do
      assert :ok = Lock.release(dir)
      refute Lock.held?(dir)
    end

    test "a lock older than five minutes is stale: it is not held, and it is taken over", %{
      dir: dir
    } do
      assert :ok = Lock.acquire(dir)
      old = System.os_time(:second) - 600
      File.touch!(Path.join(dir, "flush.lock"), old)

      refute Lock.held?(dir)
      assert :ok = Lock.acquire(dir)
      assert Lock.held?(dir)
    end

    test "a state directory that cannot be made is an io error", %{dir: dir} do
      File.mkdir_p!(dir)
      blocker = Path.join(dir, "blocker")
      File.write!(blocker, "x")

      assert {:error, {:io, _reason}} = Lock.acquire(Path.join(blocker, "state"))
    end

    test "a lock that cannot be created for another reason is an io error, not a hold", %{
      dir: dir
    } do
      File.mkdir_p!(dir)
      File.chmod!(dir, 0o500)
      on_exit(fn -> File.chmod!(dir, 0o755) end)

      assert {:error, {:io, :eacces}} = Lock.acquire(dir)
    end
  end

  describe "the sink state document" do
    test "reads back what was written", %{dir: dir} do
      state = %State{
        key: "acme.local",
        cursor: 12,
        failures: 2,
        breaker_until: 1_700_000_100,
        claimed_by: "flusher",
        lease_until: 1_700_000_050
      }

      assert :ok = State.write(dir, state)
      assert State.read(dir, "acme.local") == state
    end

    test "a missing document reads as nothing settled", %{dir: dir} do
      assert State.read(dir, "acme.none") == %State{key: "acme.none"}
    end

    test "a document that is not an object reads as nothing settled", %{dir: dir} do
      File.mkdir_p!(Path.join(dir, "sink-state"))
      File.write!(Path.join([dir, "sink-state", "acme.list.json"]), "[1, 2]")

      assert State.read(dir, "acme.list") == %State{key: "acme.list"}
    end

    test "a document that is missing fields reads them as their defaults", %{dir: dir} do
      File.mkdir_p!(Path.join(dir, "sink-state"))
      File.write!(Path.join([dir, "sink-state", "acme.bare.json"]), ~s({"cursor": 3}))

      assert State.read(dir, "acme.bare") == %State{key: "acme.bare", cursor: 3}
    end
  end
end
