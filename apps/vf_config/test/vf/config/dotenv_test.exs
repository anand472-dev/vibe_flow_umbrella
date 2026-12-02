defmodule Vf.Config.DotenvTest do
  use ExUnit.Case, async: true

  alias Vf.Config.{Dotenv, TestRepo}

  test "parses KEY=VALUE lines, skipping blanks and comments" do
    text = "# a comment\n\nFIRST=one\n  SECOND = two  \n#commented=1\n"

    assert Dotenv.parse(text) == {:ok, %{"FIRST" => "one", "SECOND" => "two"}}
  end

  test "strips one matching pair of quotes and keeps the rest of the value" do
    text = ~s(A="quoted value"\nB='single'\nC="unbalanced\nD=a=b\nE=""\n)

    assert Dotenv.parse(text) ==
             {:ok, %{"A" => "quoted value", "B" => "single", "C" => ~s("unbalanced), "D" => "a=b", "E" => ""}}
  end

  test "accepts CRLF line endings" do
    assert Dotenv.parse("A=1\r\nB=2\r\n") == {:ok, %{"A" => "1", "B" => "2"}}
  end

  test "a line without = or with an invalid name is an error that names the line" do
    assert Dotenv.parse("A=1\nno equals\n") == {:error, "line 2: expected KEY=VALUE"}
    assert Dotenv.parse("export A=1\n") == {:error, "line 1: expected KEY=VALUE"}
    assert Dotenv.parse("1A=1\n") == {:error, "line 1: expected KEY=VALUE"}
  end

  test "load reads <root>/.env, and a missing file gives an empty map" do
    root = TestRepo.new()
    assert Dotenv.load(root) == {:ok, %{}}

    TestRepo.write!(root, ".env", "A=1\n")
    assert Dotenv.load(root) == {:ok, %{"A" => "1"}}
  end

  test "load reports an invalid .env with its path" do
    root = TestRepo.new()
    TestRepo.write!(root, ".env", "bad\n")

    assert Dotenv.load(root) == {:error, {:invalid, Path.join(root, ".env"), "line 1: expected KEY=VALUE"}}
  end
end
