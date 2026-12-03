defmodule Vf.Spool.PathEnvTest do
  use ExUnit.Case, async: true

  alias Vf.Spool.PathEnv

  test "VF_STATE_DIR wins on every OS" do
    env = %PathEnv{vf_state_dir: "/s", xdg_state_home: "/x", home: "/h", local_app_data: "/l"}

    assert PathEnv.state_dir(env, :unix) == "/s"
    assert PathEnv.state_dir(env, :windows) == "/s"
  end

  test "unix uses XDG_STATE_HOME, then HOME, and ignores LOCALAPPDATA" do
    assert PathEnv.state_dir(%PathEnv{xdg_state_home: "/x", home: "/h"}, :unix) == "/x/vf"

    assert PathEnv.state_dir(%PathEnv{home: "/h", local_app_data: "/l"}, :unix) ==
             "/h/.local/state/vf"
  end

  test "windows uses LOCALAPPDATA, then HOME, and ignores XDG_STATE_HOME" do
    assert PathEnv.state_dir(%PathEnv{local_app_data: "/l", xdg_state_home: "/x"}, :windows) ==
             "/l/vf"

    assert PathEnv.state_dir(%PathEnv{home: "/h", xdg_state_home: "/x"}, :windows) ==
             "/h/.local/state/vf"
  end

  test "with no input naming a state directory, the lookup raises" do
    # struct/1 rather than a literal: the type checker otherwise reports this deliberately empty
    # input as a call that can never succeed.
    empty = struct(PathEnv)

    assert_raise ArgumentError, ~r/no state directory/, fn ->
      PathEnv.state_dir(empty, :unix)
    end
  end
end
