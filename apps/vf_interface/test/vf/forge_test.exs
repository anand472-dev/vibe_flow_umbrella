defmodule Vf.ForgeTest do
  use ExUnit.Case, async: true

  alias Vf.Forge
  alias Vf.Forge.ForgeRepo

  @rejected {:error, {:usage, "not a remote URL this build understands"}}

  describe "FG-1 parse_remote/1" do
    test "an scp-like remote has no port" do
      assert {:ok, %ForgeRepo{host: "github.com", port: nil, owner: "owner", name: "name"}} =
               Forge.parse_remote("git@github.com:owner/name.git")
    end

    test "an scp-like remote may name a user" do
      assert {:ok, %ForgeRepo{host: "host.example", owner: "o", name: "n"}} =
               Forge.parse_remote("deploy@host.example:o/n")
    end

    test "an https remote without a port has port nil" do
      assert {:ok, %ForgeRepo{host: "github.com", port: nil, owner: "owner", name: "name"}} =
               Forge.parse_remote("https://github.com/owner/name")
    end

    test "an https remote with a port has an integer port" do
      assert {:ok,
              %ForgeRepo{host: "forge.example.org", port: 8443, owner: "owner", name: "name"}} =
               Forge.parse_remote("https://forge.example.org:8443/owner/name.git")
    end

    test "an explicit default port is kept for https" do
      assert {:ok, %ForgeRepo{port: 443}} = Forge.parse_remote("https://github.com:443/o/n")
    end

    test "an http remote is accepted, with or without a port" do
      assert {:ok, %ForgeRepo{port: nil, name: "n"}} =
               Forge.parse_remote("http://forge.example.org/o/n")

      assert {:ok, %ForgeRepo{port: 8080}} =
               Forge.parse_remote("http://forge.example.org:8080/o/n")
    end

    test "an ssh remote with a port has port nil, because the port is dropped (F-I6)" do
      assert {:ok, %ForgeRepo{host: "forge.example.org", port: nil, owner: "owner", name: "name"}} =
               Forge.parse_remote("ssh://git@forge.example.org:2222/owner/name.git")
    end

    test "an ssh remote without a port has port nil" do
      assert {:ok, %ForgeRepo{port: nil, owner: "o", name: "n"}} =
               Forge.parse_remote("ssh://git@h/o/n")
    end

    test "a .git suffix and trailing slashes are dropped from the name" do
      assert {:ok, %ForgeRepo{name: "n"}} = Forge.parse_remote("https://github.com/o/n.git/")
      assert {:ok, %ForgeRepo{name: "n"}} = Forge.parse_remote("https://github.com/o/n//")
    end

    test "the owner is every segment before the last, so GitLab subgroups work" do
      assert {:ok, %ForgeRepo{owner: "group/sub", name: "project"}} =
               Forge.parse_remote("https://gitlab.com/group/sub/project.git")
    end

    test "the host is lowercased" do
      assert {:ok, %ForgeRepo{host: "github.com"}} = Forge.parse_remote("https://GitHub.COM/o/n")
    end

    test "userinfo is ignored and never stored" do
      assert {:ok, %ForgeRepo{host: "github.com", owner: "o", name: "n"} = repo} =
               Forge.parse_remote("https://user:s3cret@github.com/o/n")

      refute inspect(repo) =~ "s3cret"
    end
  end

  describe "parse_remote/1 rejects a remote with a usage error" do
    for url <- [
          "",
          "github.com/o/n",
          "https://github.com/onlyone",
          "https://github.com/o//n",
          "https://github.com/o/.git",
          "https://github.com/",
          "https://github.com:/o/n",
          "https://github.com:0/o/n",
          "https://github.com:70000/o/n",
          "https://github.com:99999999999999999999999/o/n",
          "ssh://git@host:0/o/n",
          "ftp://github.com/o/n",
          " https://github.com/o/n",
          "https://github.com/o/n ",
          "https://github.com/o n",
          "git@host:a//b",
          "a:b:c",
          "git@:"
        ] do
      test "#{inspect(url)}" do
        assert Forge.parse_remote(unquote(url)) == @rejected
      end
    end

    test "a rejected error never repeats the URL or the token in it (F-I3)" do
      assert {:error, {:usage, message}} =
               Forge.parse_remote("https://user:SECRET-TOKEN@github.com/onlyone")

      refute message =~ "SECRET"
      refute message =~ "github.com"
      assert message == "not a remote URL this build understands"
    end
  end

  describe "FG-2 detect/2 recognises the known hosts" do
    test "github.com is github" do
      assert Forge.detect("https://github.com/o/n", nil) == {:ok, :github}
    end

    test "gitlab.com is gitlab" do
      assert Forge.detect("https://gitlab.com/o/n", nil) == {:ok, :gitlab}
    end

    test "codeberg.org is forgejo" do
      assert Forge.detect("https://codeberg.org/o/n", nil) == {:ok, :forgejo}
    end

    test "detection compares hosts case-insensitively" do
      assert Forge.detect("https://GITHUB.com/o/n", nil) == {:ok, :github}
    end

    test "the port plays no part in detection" do
      assert Forge.detect("https://github.com:8443/o/n", nil) == {:ok, :github}
      assert Forge.detect("git@codeberg.org:o/n.git", nil) == {:ok, :forgejo}
    end
  end

  describe "FG-3 the hint overrides the known host" do
    test "a hint wins over the known host" do
      assert Forge.detect("https://github.com/o/n", :gitea) == {:ok, :gitea}
    end

    test "a hint applies to an unknown host" do
      assert Forge.detect("https://unknown.example/o/n", :forgejo) == {:ok, :forgejo}
    end
  end

  describe "FG-4 an unknown host" do
    test "gives {:unknown, host} with the host lowercased" do
      assert Forge.detect("https://forge.example.org/o/n", nil) ==
               {:ok, {:unknown, "forge.example.org"}}

      assert Forge.detect("https://FORGE.example.org/o/n", nil) ==
               {:ok, {:unknown, "forge.example.org"}}
    end
  end

  describe "D-forge-hint-order: a parse error wins over the hint" do
    test "an unparseable URL is an error even with a hint" do
      assert Forge.detect("https://github.com/only", :gitea) ==
               {:error, {:usage, "not a remote URL this build understands"}}
    end
  end

  describe "flavour_from_name/1" do
    test "accepts the four exact lowercase names" do
      assert Forge.flavour_from_name("gitea") == {:ok, :gitea}
      assert Forge.flavour_from_name("forgejo") == {:ok, :forgejo}
      assert Forge.flavour_from_name("github") == {:ok, :github}
      assert Forge.flavour_from_name("gitlab") == {:ok, :gitlab}
    end

    test "rejects codeberg (D-codeberg) and any other spelling" do
      for name <- ["codeberg", "GitHub", "", " github", "github ", nil] do
        assert {:error, {:usage, message}} = Forge.flavour_from_name(name)
        assert message == "forge.flavour must be forgejo, github, gitlab or gitea"
      end
    end
  end

  describe "F-I1 the functions are total for binary input" do
    @awkward [
      "",
      " ",
      "://",
      ":",
      "@",
      "@:",
      "a",
      "a:",
      "://a",
      "https://",
      "https:///",
      "ssh://:",
      "git@:",
      "\n",
      "é://ü/ö",
      String.duplicate("a", 5_000),
      "https://" <> String.duplicate("h", 300) <> "/o/n",
      "https://h:99999999999999999999999/o/n",
      "git@h:" <> String.duplicate("/", 10)
    ]

    test "parse_remote/1 returns a repository or a usage error, and never raises" do
      for url <- @awkward do
        assert match?({:ok, %ForgeRepo{}}, Forge.parse_remote(url)) or
                 match?({:error, {:usage, _}}, Forge.parse_remote(url)),
               inspect(url)
      end
    end

    test "detect/2 returns a flavour or a usage error, and never raises" do
      for url <- @awkward, hint <- [nil, :gitea] do
        assert match?({:ok, _}, Forge.detect(url, hint)) or
                 match?({:error, {:usage, _}}, Forge.detect(url, hint)),
               inspect({url, hint})
      end
    end
  end

  test "an invalid hint is a programming error, not a returned error" do
    hint = String.to_atom("codeberg")
    assert_raise FunctionClauseError, fn -> Forge.detect("https://github.com/o/n", hint) end
  end
end
