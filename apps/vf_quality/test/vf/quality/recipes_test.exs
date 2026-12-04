defmodule Vf.Quality.RecipesTest do
  use ExUnit.Case, async: true

  alias Vf.Quality.{FakeJust, Recipes}
  alias Vf.TestRepo.Tmp

  # A repository directory with one file of the given name, which is the justfile unless told otherwise.
  defp repo(file \\ "justfile") do
    root = Tmp.dir("vf_quality_recipes_")
    File.mkdir_p!(root)
    File.write!(Path.join(root, file), "vf-check:\n    true\n")
    root
  end

  defp answer(result), do: fn _binary, _args, _opts -> result end

  describe "find_just/1" do
    test "finds the just binary on the PATH of the environment" do
      bin = Path.join(Tmp.dir("vf_quality_find_"), "bin")
      FakeJust.write!(bin, %{})

      assert Recipes.find_just(%{"PATH" => bin}) == Path.join(bin, "just")
    end

    test "is nil when just is not on that PATH, or there is no PATH" do
      assert Recipes.find_just(%{"PATH" => ""}) == nil
      assert Recipes.find_just(%{}) == nil
    end
  end

  describe "justfile?/1" do
    test "is true for each name a justfile can have, and false for a repository without one" do
      for name <- ["justfile", "Justfile", ".justfile"] do
        assert Recipes.justfile?(repo(name))
      end

      refute Recipes.justfile?(repo("Makefile"))
    end
  end

  describe "discover/3" do
    test "a repository with no justfile is an error, and just is not run" do
      root = repo("Makefile")
      test = self()

      runner = fn _binary, _args, _opts ->
        send(test, :ran)
        {:ok, {"{}", 0}}
      end

      assert Recipes.discover(root, "just", runner) == {:error, "no justfile in the repository"}
      refute_received :ran
    end

    test "a justfile can be named justfile, Justfile or .justfile" do
      dump = ~s({"recipes": {"vf-check": {}}})

      for name <- ["justfile", "Justfile", ".justfile"] do
        assert Recipes.discover(repo(name), "just", answer({:ok, {dump, 0}})) ==
                 {:ok, ["vf-check"]},
               name
      end
    end

    test "returns the names of the recipes that the dump lists" do
      dump = ~s({"recipes": {"vf-test": {}, "vf-check": {}}, "aliases": {}})

      assert {:ok, names} = Recipes.discover(repo(), "just", answer({:ok, {dump, 0}}))
      assert Enum.sort(names) == ["vf-check", "vf-test"]
    end

    test "runs just --dump --dump-format json in the repository" do
      root = repo()
      test = self()

      runner = fn binary, args, opts ->
        send(test, {:called, binary, args, opts})
        {:ok, {~s({"recipes": {}}), 0}}
      end

      assert Recipes.discover(root, "/bin/just", runner) == {:ok, []}
      assert_received {:called, "/bin/just", ["--dump", "--dump-format", "json"], opts}
      assert opts[:cd] == root
    end

    test "a dump that exits non-zero is an error with its output" do
      assert Recipes.discover(repo(), "just", answer({:ok, {"error: bad\n", 1}})) ==
               {:error, "just --dump exited 1: error: bad"}
    end

    test "a dump that cannot run is an error with the reason" do
      assert Recipes.discover(repo(), "just", answer({:error, :enoent})) ==
               {:error, "just --dump could not run: :enoent"}
    end

    test "an output that is not a recipe list is an error" do
      for output <- ["not json", "[]", ~s({"recipes": []})] do
        assert Recipes.discover(repo(), "just", answer({:ok, {output, 0}})) ==
                 {:error, "just --dump gave no recipe list"},
               output
      end
    end
  end
end
