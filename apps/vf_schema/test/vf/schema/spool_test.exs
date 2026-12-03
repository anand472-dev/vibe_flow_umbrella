defmodule Vf.Schema.SpoolTest do
  use ExUnit.Case, async: true

  # S-8 to S-11 run against a fresh directory per test. The layout golden fixture is the
  # record of what migrate/1 creates on an empty spool (S-11).

  alias Vf.Schema.Spool

  @moduletag :tmp_dir
  @fixtures Path.expand("../../fixtures/spool", __DIR__)
  @supported length(Spool.migrations())

  setup context do
    # ExUnit keeps tmp_dir after the run, so each test removes its own directory.
    on_exit(fn -> File.rm_rf!(context.tmp_dir) end)
    %{spool: Path.join(context.tmp_dir, "spool")}
  end

  defp read_schema(spool) do
    spool |> Path.join("schema") |> File.read!() |> String.trim() |> String.to_integer()
  end

  # Every path under `dir`, relative, with directories marked by a trailing slash.
  defp layout(dir) do
    dir
    |> Path.join("**")
    |> Path.wildcard(match_dot: true)
    |> Enum.map(fn path ->
      relative = Path.relative_to(path, dir)
      if File.dir?(path), do: relative <> "/", else: relative
    end)
    |> Enum.sort()
  end

  # Every path under `dir` with the bytes of each file, for "nothing changed" checks.
  defp snapshot(dir) do
    dir
    |> Path.join("**")
    |> Path.wildcard(match_dot: true)
    |> Map.new(fn path ->
      contents = if File.dir?(path), do: :dir, else: File.read!(path)
      {Path.relative_to(path, dir), contents}
    end)
  end

  test "S-8: migrate on an empty directory writes the migration count as the version", %{
    spool: spool
  } do
    assert Spool.migrate(spool) == :ok
    assert Spool.check_version(spool) == {:ok, :current}
    assert read_schema(spool) == length(Spool.migrations())
  end

  test "S-9: migrating twice leaves the version and the files unchanged (I3)", %{spool: spool} do
    assert Spool.migrate(spool) == :ok
    before = snapshot(spool)

    assert Spool.migrate(spool) == :ok
    assert snapshot(spool) == before
  end

  test "S-10: a schema file one above this build is :newer, and the spool is not written (I4)", %{
    spool: spool
  } do
    assert Spool.migrate(spool) == :ok
    File.write!(Path.join([spool, "segments", "machine.seg"]), "frame\n")
    File.write!(Path.join(spool, "schema"), "#{@supported + 1}\n")
    before = snapshot(spool)

    assert Spool.check_version(spool) == {:ok, :newer}
    assert Spool.migrate(spool) == {:error, {:newer, @supported + 1, @supported}}
    assert snapshot(spool) == before
  end

  test "S-11: the layout after migrate matches the golden fixture", %{spool: spool} do
    assert Spool.migrate(spool) == :ok

    golden = @fixtures |> Path.join("layout.json") |> File.read!() |> JSON.decode!()

    assert layout(spool) == golden["entries"]
    assert File.read!(Path.join(spool, "schema")) == golden["schema"]
  end

  test "I2: the published migrations are unchanged" do
    golden = @fixtures |> Path.join("migrations.json") |> File.read!() |> JSON.decode!()

    actual =
      Enum.map(Spool.migrations(), fn {name, steps} ->
        [name, Enum.map(steps, fn {op, arg} -> [Atom.to_string(op), arg] end)]
      end)

    assert actual == golden
  end

  test "a missing spool is :older, and an older spool is migrated up to the current version", %{
    spool: spool
  } do
    assert Spool.check_version(spool) == {:ok, :older}

    File.mkdir_p!(Path.join(spool, "segments"))
    File.write!(Path.join(spool, "schema"), "1\n")
    assert Spool.check_version(spool) == {:ok, :older}

    assert Spool.migrate(spool) == :ok
    assert Spool.check_version(spool) == {:ok, :current}
    assert read_schema(spool) == @supported
  end

  test "stored_version reads the version without changing the spool", %{spool: spool} do
    assert Spool.stored_version(spool) == {:ok, 0}

    File.mkdir_p!(spool)
    File.write!(Path.join(spool, "schema"), "3\n")

    assert Spool.stored_version(spool) == {:ok, 3}
    assert File.read!(Path.join(spool, "schema")) == "3\n"
  end

  test "a version file that is not a count is corrupt", %{spool: spool} do
    File.mkdir_p!(spool)

    for contents <- ["four\n", "-1\n", "1.5\n"] do
      File.write!(Path.join(spool, "schema"), contents)

      assert Spool.check_version(spool) == {:error, {:corrupt, contents}}
      assert Spool.migrate(spool) == {:error, {:corrupt, contents}}
    end
  end

  test "a version file that cannot be read is an io error", %{spool: spool} do
    File.mkdir_p!(Path.join(spool, "schema"))

    assert {:error, {:io, _reason}} = Spool.check_version(spool)
    assert {:error, {:io, _reason}} = Spool.migrate(spool)
  end

  test "a failed step leaves the version file unwritten", %{spool: spool} do
    File.mkdir_p!(spool)
    File.write!(Path.join(spool, "segments"), "not a directory")

    assert {:error, {:io, _reason}} = Spool.migrate(spool)
    refute File.exists?(Path.join(spool, "schema"))
  end

  test "a version file that cannot be replaced is an io error", %{spool: spool} do
    File.mkdir_p!(Path.join(spool, "schema.tmp"))

    assert {:error, {:io, _reason}} = Spool.migrate(spool)
    refute File.exists?(Path.join(spool, "schema"))
  end
end
