defmodule Vf.SchemaTest do
  use ExUnit.Case, async: true

  doctest Vf.Schema

  # Eight spellings of one remote (S-5). Each must normalise to github.com/o/r.
  @eight_forms [
    "git@github.com:o/r.git",
    "git@github.com:o/r",
    "https://github.com/o/r",
    "https://github.com/o/r.git",
    "https://github.com/o/r/",
    "https://user:token@github.com/o/r.git",
    "ssh://git@github.com/o/r",
    "ssh://git@GitHub.com/o/r.git/"
  ]

  @path_pieces ["a", "b", "/", ".", ":", "git", ".git", "_", "Q", "@", " ", "//"]

  @cases 100
  @printable_pool Enum.map(32..126, &<<&1::utf8>>) ++ ["\t", "\n", "İ", "é", "日"]

  describe "normalise_origin/1 (S-5, I5)" do
    test "the eight URL forms of one remote map to github.com/o/r" do
      for form <- @eight_forms do
        assert Vf.Schema.normalise_origin(form) == "github.com/o/r", form
      end
    end

    test "the three I5 forms map to one value" do
      values =
        ["git@host:o/r.git", "https://host/o/r/", "ssh://git@host/o/r"]
        |> Enum.map(&Vf.Schema.normalise_origin/1)

      assert values == ["host/o/r", "host/o/r", "host/o/r"]
    end

    test "a numeric port is kept, as the Rust build keeps it" do
      assert Vf.Schema.normalise_origin("ssh://host:2222/o/r") == "host:2222/o/r"
    end

    test "a host with no path keeps the host only" do
      assert Vf.Schema.normalise_origin("https://u@Host.git") == "host"
    end

    test "a non-numeric colon in a URL is dropped with what follows it" do
      assert Vf.Schema.normalise_origin("https://a:b/c") == "a/c"
    end

    test "a leading slash on the scp path is not kept" do
      assert Vf.Schema.normalise_origin("git@host:/o/r.git") == "host/o/r"
    end

    test "an empty origin and a bare slash normalise to the empty string" do
      assert Vf.Schema.normalise_origin("") == ""
      assert Vf.Schema.normalise_origin("/") == ""
    end

    test "a path that contains :// is not read as a scheme" do
      assert Vf.Schema.normalise_origin("host/a://b") == "host/a://b"
    end

    test "surrounding whitespace is trimmed" do
      assert Vf.Schema.normalise_origin("  https://github.com/o/r \n") == "github.com/o/r"
    end
  end

  describe "normalise_origin/1 is idempotent (S-6, I5)" do
    test "the eight forms and the awkward cases are stable on a second application" do
      awkward = [
        "https://a:b/c",
        "ssh://host:2222//o/r",
        "x@ b/c",
        "h: x/y",
        "a /.git",
        "/",
        # Found by fuzzing: the scp split left a tab at the end of the host.
        "t\t:G",
        "İ/x"
      ]

      for input <- @eight_forms ++ awkward do
        once = Vf.Schema.normalise_origin(input)
        assert Vf.Schema.normalise_origin(once) == once, input
      end
    end

    test "applying normalise_origin twice equals applying it once, for any origin" do
      :rand.seed(:exsss, {1, 2, 3})

      for _ <- 1..@cases do
        once = Vf.Schema.normalise_origin(random_origin())
        assert Vf.Schema.normalise_origin(once) == once
      end
    end
  end

  describe "repo_id/2" do
    test "two spellings of one remote give one id" do
      ids = Enum.map(@eight_forms, &Vf.Schema.repo_id("abc", &1))
      assert Enum.uniq(ids) == [Vf.Schema.repo_id("abc", "github.com/o/r")]
    end

    test "the id is r: plus 16 lowercase hex digits" do
      assert Vf.Schema.repo_id("abc", "github.com/o/r") =~ ~r/\Ar:[0-9a-f]{16}\z/
    end

    test "a missing origin hashes as the empty string, and differs from a present one" do
      assert Vf.Schema.repo_id("abc", nil) == Vf.Schema.repo_id("abc", "")
      refute Vf.Schema.repo_id("abc", nil) == Vf.Schema.repo_id("abc", "host/o/r")
    end

    test "the root commit and the origin are separated by a NUL byte" do
      refute Vf.Schema.repo_id("ab", "c") == Vf.Schema.repo_id("abc", nil)
    end
  end

  describe "human_id/2 (S-7, I6)" do
    test "two emails give two ids, and neither id contains its email" do
      a = Vf.Schema.human_id("salt", "alice@example.com")
      b = Vf.Schema.human_id("salt", "bob@example.com")

      refute a == b
      assert a =~ ~r/\Auser:[0-9a-f]{16}\z/
      refute a =~ "alice"
      refute a =~ "example"
      refute b =~ "bob"
    end

    test "the email is trimmed and lowercased before hashing" do
      assert Vf.Schema.human_id("salt", "  Dev@Example.com\n") ==
               Vf.Schema.human_id("salt", "dev@example.com")
    end

    test "the salt changes the id" do
      refute Vf.Schema.human_id("salt-a", "dev@example.com") ==
               Vf.Schema.human_id("salt-b", "dev@example.com")
    end
  end

  test "schema_version/0 is the envelope version 1" do
    assert Vf.Schema.schema_version() == 1
  end

  # Seeded draws stand in for StreamData, so the port needs no test dependency.
  defp random_origin do
    if Enum.random([true, false]),
      do: random_text(@printable_pool, 40),
      else: random_remote_url()
  end

  defp random_remote_url do
    parts = Enum.map(1..Enum.random(0..6)//1, fn _ -> Enum.random(@path_pieces) end)

    Enum.random(["", " ", "\t"]) <>
      Enum.random(["", "https://", "ssh://", "git://", "a/b://"]) <>
      Enum.random(["", "git@", "user:pw@", "u@", "@"]) <>
      Enum.random(["github.com", "GitHub.com", "h", "x:y", ""]) <>
      Enum.random(["", ":22", ":2222", ":"]) <>
      Enum.random(["/", ":", "/:", ""]) <>
      Enum.join(parts) <>
      Enum.random(["", "/", ".git", ".git/", "//", ".git.git", " "])
  end

  defp random_text(pool, max) do
    Enum.map_join(1..Enum.random(0..max)//1, fn _ -> Enum.random(pool) end)
  end
end
