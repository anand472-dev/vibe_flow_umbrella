defmodule Vf.Composite.StateTest do
  # async: false, because the repository setup captures the standard error device.
  use ExUnit.Case, async: false

  alias Vf.Composite.{State, TestRepo}

  @state %State{
    id: "evt-1",
    command: "sync",
    path: "/work/topic",
    branch: "feature/x",
    steps: [
      {:fetch},
      {:fast_forward, "master", "refs/remotes/origin/master"},
      {:rebase, "dev"},
      {:remap}
    ],
    next: 2,
    status: {:stopped, :rebase, "vf sync --continue"},
    rebase: %{branch: "feature/x", head: "aaa", upstream: "bbb"},
    moved: [%{ref: "refs/heads/master", before: "old", after: "new"}],
    tip: "ccc",
    resumes: 1
  }

  describe "encode and decode" do
    test "a state decodes to the state it was encoded from" do
      assert {:ok, @state} = State.decode(State.encode(@state))
    end

    test "the merge-ff step of a topic or a base, and the tip of a retest stop, round-trip" do
      state = %State{
        id: "e",
        command: "sync",
        path: "/p",
        branch: nil,
        steps: [
          {:merge_ff, "dev", "refs/remotes/origin/dev"},
          {:merge_ff, "feature/x", "refs/remotes/origin/feature/x"},
          {:retest}
        ],
        status: {:stopped, :retest, "vf sync --continue"},
        tip: "ddd"
      }

      assert {:ok, ^state} = State.decode(State.encode(state))
    end

    test "a running state with no rebase and no moves round-trips" do
      state = %State{
        id: "e",
        command: "rebase",
        path: "/p",
        branch: "feature/x",
        steps: [{:remap}]
      }

      assert {:ok, ^state} = State.decode(State.encode(state))
    end

    test "a base that sync fast-forwards to its remote round-trips" do
      state = %State{
        id: "e",
        command: "sync",
        path: "/p",
        branch: nil,
        steps: [{:fetch}, {:merge_ff, "dev", "refs/remotes/origin/dev"}],
        next: 1
      }

      assert {:ok, ^state} = State.decode(State.encode(state))
    end

    test "a state of a run with no branch round-trips, since a branch can be nil" do
      state = %State{id: "e", command: "update", path: "/p", branch: nil, steps: []}
      assert {:ok, ^state} = State.decode(State.encode(state))
    end

    test "each stop point decodes to its own atom" do
      for point <- [:fetch, :fast_forward, :rebase, :remap] do
        state = %{@state | status: {:stopped, point, "vf sync --continue"}}
        assert {:ok, %{status: {:stopped, ^point, _}}} = State.decode(State.encode(state))
      end
    end

    test "text that is not JSON is corrupt" do
      assert {:error, :corrupt} = State.decode("{not json")
    end

    test "JSON of another shape, or another version, is corrupt" do
      assert {:error, :corrupt} = State.decode("[1, 2]")

      assert {:error, :corrupt} =
               State.decode(Regex.replace(~r/"v":1/, State.encode(@state), "\"v\":2"))
    end

    test "each field is checked, so a field of the wrong shape is corrupt" do
      encoded = JSON.decode!(State.encode(@state))

      broken = [
        Map.delete(encoded, "id"),
        Map.put(encoded, "id", ""),
        Map.put(encoded, "command", 3),
        Map.put(encoded, "path", nil),
        Map.put(encoded, "branch", 7),
        Map.put(encoded, "next", -1),
        Map.put(encoded, "next", 9),
        Map.put(encoded, "resumes", "x"),
        Map.put(encoded, "steps", "x"),
        Map.put(encoded, "steps", [["bogus"]]),
        Map.put(encoded, "steps", [["fast_forward", "a"]]),
        Map.put(encoded, "steps", [["rebase", 1]]),
        Map.put(encoded, "status", %{
          "state" => "stopped",
          "at" => "nowhere",
          "continue_with" => "x"
        }),
        Map.put(encoded, "status", %{"state" => "stopped", "at" => "rebase", "continue_with" => 1}),
        Map.put(encoded, "status", %{"state" => "weird"}),
        Map.put(encoded, "rebase", %{"branch" => "x"}),
        Map.put(encoded, "moved", [%{"ref" => "r"}]),
        Map.put(encoded, "moved", "x")
      ]

      for map <- broken do
        assert {:error, :corrupt} = State.decode(JSON.encode!(map)), inspect(map)
      end
    end

    test "a branch of nil is accepted, and a missing one is not" do
      encoded = JSON.decode!(State.encode(@state))

      assert {:ok, %{branch: nil}} = State.decode(JSON.encode!(Map.put(encoded, "branch", nil)))
      assert {:error, :corrupt} = State.decode(JSON.encode!(Map.delete(encoded, "branch")))
    end

    test "a status of running decodes, and a rebase of nil is accepted" do
      encoded = JSON.decode!(State.encode(@state))
      running = Map.merge(encoded, %{"status" => %{"state" => "running"}, "rebase" => nil})

      assert {:ok, %{status: :running, rebase: nil}} = State.decode(JSON.encode!(running))
    end
  end

  describe "read, write and delete" do
    setup do
      scratch = TestRepo.scratch()
      dir = TestRepo.init(Path.join(scratch, "repo"))
      %{dir: dir, repo: TestRepo.repo(dir)}
    end

    test "a repository with no run in progress has no state", %{repo: repo} do
      assert {:ok, nil} = State.read(repo)
    end

    test "a written state is read back, and is in the git directory", %{dir: dir, repo: repo} do
      state = %{@state | path: dir}
      assert :ok = State.write(repo, state)

      assert File.exists?(TestRepo.state_file(dir))
      refute File.exists?(TestRepo.state_file(dir) <> ".tmp")
      assert {:ok, ^state} = State.read(repo)
    end

    test "a deleted state is gone, and deleting again is fine", %{dir: dir, repo: repo} do
      :ok = State.write(repo, %{@state | path: dir})

      assert :ok = State.delete(repo)
      assert {:ok, nil} = State.read(repo)
      assert :ok = State.delete(repo)
    end

    test "a state file that is corrupt is a refusal, not a crash", %{dir: dir, repo: repo} do
      File.write!(TestRepo.state_file(dir), "garbage")

      assert {:error, {:refused, message}} = State.read(repo)
      assert message =~ "the state of the composite run is corrupt"
    end

    test "a state that cannot be written is a failed write", %{dir: dir, repo: repo} do
      File.mkdir_p!(TestRepo.state_file(dir) <> ".tmp")

      assert {:error, {:failed, message}} = State.write(repo, @state)
      assert message =~ "could not write the composite run"
    end

    test "a state file that cannot be read is a failed read", %{dir: dir, repo: repo} do
      File.mkdir_p!(TestRepo.state_file(dir))

      assert {:error, {:failed, message}} = State.read(repo)
      assert message =~ "could not read the composite run"
    end
  end
end
