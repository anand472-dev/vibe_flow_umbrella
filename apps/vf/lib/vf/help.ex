defmodule Vf.Help do
  @moduledoc """
  The per-command help of `vf`: the text that `vf <command> -h` and `vf <command> --help` print.
  `Vf.Main` answers those flags with `usage/1`, before the command is dispatched, so the help
  runs nothing.

  Every command has the same shape, in this order:

    * a usage line, `usage: vf <command> <arguments>`, then a blank line;
    * one paragraph of two or three sentences: what the command does, and when to use it;
    * `Options:` and one line per option, when the command has options;
    * `Examples:` and two to four examples, each a line `  $ vf ...` followed by an indented
      comment line that says what the example does;
    * when the command is refused or not built yet, a final paragraph that says so.

  The names are the ones `Vf.Main` gives a command: `debug event` for `vf debug event`, and
  `policy get` for `vf policy get`.
  """

  @texts %{
    "rebase" => """
    usage: vf rebase [--continue | --abort]

    Rebases the current topic branch onto the base it started from, and copies the attestations of the rebased commits onto their new commits. It fetches nothing, and a branch that is not a topic is refused. A conflict stops with exit 3: resolve it, then run --continue, or run --abort to put the branch back.

    Options:
      --continue  go on after the conflict is resolved
      --abort     undo the stopped rebase, and put the branch back

    Examples:
      $ vf rebase
        # rebase the current topic onto its base
      $ vf rebase --continue
        # go on with the rebase, after the conflict is resolved
      $ vf rebase --abort
        # undo a rebase that stopped on a conflict
    """,
    "update" => """
    usage: vf update [--continue | --abort]

    Updates the current branch from its base: a topic is rebased onto the base it started from, and dev is rebased onto master. A topic with no commits of its own moves forward by fast-forward, so no merge commit is made, and master has no base, so it is refused. A conflict stops with exit 3: resolve it, then run --continue, or run --abort to undo the update.

    Options:
      --continue  go on after the conflict is resolved
      --abort     undo the stopped update, and put the branch back

    Examples:
      $ vf update
        # update the current topic from its base, or dev from master
      $ vf update --continue
        # go on with the update, after the conflict is resolved
      $ vf update --abort
        # undo an update that stopped on a conflict
    """,
    "sync" => """
    usage: vf sync [--continue | --abort]

    From a topic or a base, fetches origin and fast-forwards the checked-out branch, master and dev to origin's copies (dev to master too, when branches.linear is set), and it never pushes; a diverged branch is refused. A base stops there; a topic is rebased onto its base, then retested in its worktree with the check and test recipes of vf test (vf-check and vf-test by default), and a repository with no justfile prints a SKIP line for the retest. A conflict or a failing retest stops with exit 3: fix it, then run --continue, or run --abort to undo the sync.

    Options:
      --continue  go on after a conflict is resolved, or run the retest again after a failing one
      --abort     undo the stopped sync; after a failing retest it returns the topic to its commit before the rebase, and is refused when the branch has moved since

    Examples:
      $ vf sync
        # on a topic: fetch origin, bring the branches up to it, rebase, and retest
      $ vf sync --continue
        # go on after a conflict is resolved, or run the retest again
      $ vf sync --abort
        # undo a sync that stopped
    """,
    "doctor" => """
    usage: vf doctor

    Checks the tools, the repository, the policy, the delivery settings and the forge, and prints one PASS, WARN or FAIL line for each check. It changes nothing on disk. It fails with exit 1 when a check fails, and with exit 127 when a required tool is not on PATH. When a forge token is set, the forge's auth probe runs, which makes a network request. It takes no argument: any argument, --probe included, is a usage error.

    Examples:
      $ vf doctor
        # check the tools, the repository, the policy, the delivery and the forge
      $ vf doctor
        # the same checks; the forge's login is checked too when a token is set
    """,
    "help" => """
    usage: vf help

    Lists the commands that vf has, one line each, and marks the commands that are not built or not available yet. vf help, vf --help and vf -h print the same list, whatever follows them. vf <command> -h prints that command's usage, and runs nothing.

    Examples:
      $ vf help
        # list the commands
      $ vf status -h
        # print the usage of status, and run nothing
    """,
    "version" => """
    usage: vf version

    Prints the version of vf, and the Elixir and OTP versions that it runs on, one per line. Include this output when you report a problem, because it names the build that ran.

    Examples:
      $ vf version
        # print the vf, Elixir and OTP versions
      $ vf version -h
        # print the usage of version, and run nothing
    """,
    "overview" => """
    usage: vf overview

    Shows the base branches and the topic branches of the flow, each with its parent and the worktree that has it checked out. Below them it shows the repository's own state: the branch checked out, the staged, unstaged and untracked changes, and the commits ahead of and behind the upstream. It only reads and takes no arguments, and it exits 1 outside a repository.

    Examples:
      $ vf overview
        # show the flow's branches, then the repository's state
      $ vf status
        # show the branch model, with each branch's type, parent, base and worktree
    """,
    "release" => """
    usage: vf release next

    Prints the bump and the next version of the umbrella. The bump is the highest among the entries under Unreleased in CHANGELOG.md at the repository root, and the next version applies it to the version of the root mix.exs, not to a tag. With no entry under Unreleased it prints "no unreleased entries", and a changelog that is missing, or has an entry that does not parse, exits 2 with the reason.

    Examples:
      $ vf release next
        # print "bump: minor" and "next: 0.6.0" when the entries give a minor bump at 0.5.0
      $ vf release
        # a usage error: exit 2, with the usage line on stderr

    Not built yet: writing the version or a tag. The command reads CHANGELOG.md and mix.exs and changes neither.
    """,
    "shell-init" => """
    usage: vf shell-init <bash|zsh|fish>

    Prints a shell function named vf. The function runs the command, then changes the shell into the directory that the file named by VF_CD holds, when the file is not empty. Evaluate its output in the shell's startup file, so that every new shell has the function.

    Examples:
      $ vf shell-init bash
        # print the function for bash
      $ vf shell-init fish
        # print the function for fish

    Not built yet: no command writes the VF_CD file, so for now the function only runs vf.
    """,
    "init" => """
    usage: vf init [--namespace NAME]

    Sets up the flow in the current repository: it writes the branch model to the gitflow keys, creates master and dev where they do not exist, and excludes .wt/ from git. A new master starts at the commit that origin's HEAD names, or at HEAD when there is none. A repository with hooks gets a warning on stderr, and no hook is run or installed.

    Options:
      --namespace NAME  write vf.namespace, the short name that scopes this repository's user policy and runtime variables

    Examples:
      $ vf init
        # set up the flow in this repository
      $ vf init --namespace team
        # the same, and write team as the namespace
    """,
    "clone" => """
    usage: vf clone URL DIR

    Clones the repository at URL into DIR, checks out dev when the remote has one, and runs vf init in the clone. DIR must be absent or an empty directory, and anything else is refused with exit 2 before the clone starts. If git cannot clone, the run exits 1 and leaves nothing behind; a failed checkout or init after the clone exits 2, and the clone stays.

    Examples:
      $ vf clone https://example.com/OWNER/REPO.git REPO
        # clone into REPO, and set up the flow in it
      $ vf clone git@example.com:OWNER/REPO.git ../REPO
        # clone over SSH into a directory beside this one
    """,
    "start" => """
    usage: vf start TOPIC [--carry]

    Starts a topic branch from the start point of its type, and checks it out in a worktree at .wt/<branch>. TOPIC is a branch name under a topic prefix, such as feature/NAME, or the bare name release or hotfix, which takes the next version after the newest version tag. The repository must be set up with vf init first, and a branch that already exists is refused.

    Options:
      --carry  move the uncommitted tracked changes into the new worktree; untracked files stay where they are

    Examples:
      $ vf start feature/login-form
        # start a feature branch from dev, in its own worktree
      $ vf start feature/login-form --carry
        # the same, and move the uncommitted tracked changes into it
      $ vf start release
        # start the next release, at the next minor version
    """,
    "add" => """
    usage: vf add <path>...

    Stages the given paths for the next commit, through the repository's git backend. It changes the index and nothing else, and it needs at least one path. A path that git cannot stage fails the run with exit 2.

    Examples:
      $ vf add lib/app.ex
        # stage one file
      $ vf add lib/app.ex test/app_test.exs
        # stage two files
    """,
    "unstage" => """
    usage: vf unstage <path>...

    Takes the given paths out of the index and keeps their changes in the working tree, which undoes vf add for those paths. It needs at least one path, and a path that git cannot unstage fails the run with exit 2.

    Examples:
      $ vf unstage lib/app.ex
        # take one file out of the index
      $ vf unstage lib/app.ex test/app_test.exs
        # take two files out of the index
    """,
    "commit" => """
    usage: vf commit [-m MESSAGE] [-y|--yes]

    Commits the staged changes on the current branch, with the attestation note that records the gate. The gate runs the check and test recipes of vf test first, and a failing gate exits 1 before anything is committed. The message is the one given with -m; without it, the agent named by commit.message.agent drafts one after you consent, and you review it unless -y is given.

    Options:
      -m MESSAGE  the commit message, used as written, with no agent
      -y, --yes   commit an agent's message without the review

    Examples:
      $ vf commit -m "Add the login form"
        # commit the staged changes with this message
      $ vf commit
        # without -m the agent would draft the message, and this build refuses that

    Not built yet: the claude, codex and agy commit-message agents, which refuse, and the size limits of commit.max_lines, commit.max_files and commit.max_file_lines.
    """,
    "status" => """
    usage: vf status

    Prints the branch model of the flow: the base branches and the topic branches, each with its type, its parent, its recorded base and its worktree. It only reads, so it moves no ref and writes no config. It needs a repository that vf init has set up.

    Examples:
      $ vf status
        # show the branch model
      $ vf overview
        # show the same branches, with the repository's own state
    """,
    "log" => """
    usage: vf log

    Lists the commits that the current branch has and its base does not, one per line, and marks each one by whether the ledger attests it. The base of a topic is the branch it started from, and the base of dev is master; master has no base, so vf log refuses it. It only reads, and it takes no arguments.

    Examples:
      $ vf log
        # list the commits of this topic that its base does not have
      $ vf status
        # show the branch model, to find the recorded base of the topic
    """,
    "tag" => """
    usage: vf tag [--check]

    Checks the umbrella's versions, the versions that its path dependencies name, mix.lock and its release tags, and prints one PASS or FAIL line for each check. With no argument, it runs the same checks and then creates the release tags: one annotated tag <app>-v<version> on HEAD for each app, with the message "<app> <version>". A tag that exists is kept, and each app prints created or exists. A failed check prints its FAIL lines, creates no tag and exits 1. Nothing is pushed.

    Options:
      --check  run the checks, and create nothing

    Examples:
      $ vf tag --check
        # check the versions, the dependencies, mix.lock and the release tags
      $ vf tag
        # check, then create the release tags that are missing

    Any other argument is refused with exit 2 and changes nothing.
    """,
    "test" => """
    usage: vf test

    Runs the check recipe and then the test recipe of the repository's justfile, by default vf-check and vf-test, and prints PASS, FAIL or SKIP for each step. A check that fails stops the run before the tests, and a step is decided by its recipe's exit code alone. The run exits 0 when no step fails, 1 when one does, and 2 when the repository has no justfile; it exits 127 when just is not on PATH.

    Examples:
      $ vf test
        # run the check and test recipes, and report each step
      $ vf commit -m "Add the login form"
        # a commit runs the same gate before it writes anything
    """,
    "promote" => """
    usage: vf promote

    Fast-forwards master, the parent of dev, to dev, so that master moves to dev in this repository. The move is refused unless it is a fast-forward, and when master is checked out in a worktree. It pushes nothing, because vf push is not available yet.

    Examples:
      $ vf promote
        # move master to dev, locally
      $ vf status
        # check the branches before you promote
    """,
    "delete" => """
    usage: vf delete TOPIC [-f]

    Deletes a topic branch with its worktree and its recorded keys. A topic that is not merged into its parent is refused, and the message gives the number of commits that the parent does not have. The branch that HEAD names is refused too, so check out another branch first.

    Options:
      -f  abandon the topic: delete it even when it is not merged into its parent

    Examples:
      $ vf delete feature/login-form
        # delete the topic, once dev has all its commits
      $ vf delete feature/login-form -f
        # abandon the topic, and delete it unmerged
    """,
    "rename" => """
    usage: vf rename TOPIC NEW-NAME

    Renames a topic branch to NEW-NAME, a topic reference of the same type, and moves its worktree and its recorded keys with it. The worktree is moved with git worktree move; when that fails, the branch and its keys go back and the run exits 2. A NEW-NAME of another type is refused, so a rename cannot turn a feature into a release.

    Examples:
      $ vf rename feature/login-form feature/login-page
        # rename the topic, and move its worktree with it
      $ vf rename bugfix/typo bugfix/spelling
        # rename a bugfix topic
    """,
    "worktree" => """
    usage: vf worktree

    Lists each worktree of the repository, one line each, with the branch that it has checked out, or detached when it has none. A worktree whose directory is gone, but not pruned, is shown as missing. It only reads, and it takes no arguments.

    Examples:
      $ vf worktree
        # list the worktrees and the branch each has checked out
      $ vf overview
        # show the flow's branches, with their worktrees
    """,
    "debug event" => """
    usage: vf debug event --data <json-object>

    Records one debug event whose payload is the JSON object given with --data, and prints the id of the run. The command event that vf records for the run holds the arguments with the --data value redacted. A value that is not a JSON object is a usage error with exit 2, and nothing is recorded.

    Options:
      --data <json-object>  the payload of the debug event, as a JSON object

    Examples:
      $ vf debug event --data '{"step": "start"}'
        # record a debug event with this payload
      $ vf debug event --data '{"step": "done", "ok": true}'
        # record a debug event whose payload holds a boolean
    """,
    "completion" => """
    usage: vf completion <bash|zsh|fish>

    Prints the completion script for the shell, which completes the vf command names after vf. The script names only the vf binary. It needs no repository, and it changes nothing.

    Examples:
      $ vf completion bash
        # print the completion script for bash
      $ vf completion zsh
        # print the completion script for zsh
    """,
    "policy" => """
    usage: vf policy list | get <key> | set <key> <value> | add <key> <value> | unset <key>

    Reads and writes the resolved policy. list prints every key with its effective value, and get prints one key's value, with the layer that sets it; both only read. set, add and unset change the user policy file, one key at a time.

    Examples:
      $ vf policy list
        # print every key and its effective value
      $ vf policy get commit.max_lines
        # print one value, and the layer that sets it
      $ vf policy set commit.max_lines 5000
        # set the line limit in the user policy file
    """,
    "policy list" => """
    usage: vf policy list

    Prints each policy key with its effective value, one per line, from the policy that this run loads. Each value comes from the last layer that sets it. It only reads, and it takes no arguments.

    Examples:
      $ vf policy list
        # print every key and its effective value
      $ vf policy get branches.linear
        # print one value, and the layer that sets it
    """,
    "policy get" => """
    usage: vf policy get <key>

    Prints the effective value of one policy key, then the layer that supplied it, as value (layer). A key that is not a policy key is a usage error with exit 2. It only reads.

    Examples:
      $ vf policy get commit.max_lines
        # print the line limit of a commit, and its layer
      $ vf policy get branches.linear
        # print whether dev is kept linear with master
    """,
    "policy set" => """
    usage: vf policy set <key> <value>

    Sets the value of one policy key in the user policy file of the user config directory, under the namespace of this repository. The file is vibeflow.json, or vf.json when only that name exists; it is refused when both exist. The key and the value are checked first: an unknown key, or a value that the key rejects, exits 2 and changes nothing. A list key takes a JSON array, such as ["a", "b"]. The repository needs a namespace (vf init --namespace NAME).

    Examples:
      $ vf policy set commit.max_lines 5000
        # set the line limit of a commit in the user file
      $ vf policy set commit.message.style conventional
        # set the message style, for every repository of this namespace
    """,
    "policy add" => """
    usage: vf policy add <key> <value>

    Appends one element to a list key in the user policy file, such as a pattern of commit.size_exclude. The list starts from the value that the user file holds, or from the default when the file holds none. A value that the list already holds changes nothing, and exits 0. A key that is not a list key exits 2.

    Examples:
      $ vf policy add commit.size_exclude '.lock$'
        # add a pattern to the list of excluded files
      $ vf policy list
        # see the values that the keys have now
    """,
    "policy unset" => """
    usage: vf policy unset <key>

    Removes one key from the user policy file, so that the key takes its value from the next layer. A key that the user file does not set is not an error: it exits 0 and says so.

    Examples:
      $ vf policy unset commit.max_lines
        # remove the line limit from the user file
      $ vf policy get commit.max_lines
        # read the key back, and the layer that now sets it
    """,
    "git" => """
    usage: vf git <args>...

    Runs git with the arguments as given, in this repository, through the git wrapper, and prints git's output. The run is recorded, and its command event holds the arguments after redaction. A git call that fails fails the run with exit 2, and git's output is in the message.

    Examples:
      $ vf git status --short
        # run git status through vf
      $ vf git log --oneline -5
        # show the last five commits, through vf

    Not available yet: git push. vf refuses it with exit 2, before the spool opens or git runs.
    """,
    "flush" => """
    usage: vf flush [--background] [--retry-now]

    Delivers the queued events to the delivery sinks that the user policy file declares, in spool order, and prints one summary line. It records no event of its own. A sink that fails five passes in a row is skipped for a while, and --retry-now clears that wait before the pass.

    Options:
      --background  run as the background kick does, one flush at a time, under the background budget
      --retry-now   clear the skipped sinks before the pass

    Examples:
      $ vf flush
        # deliver the queued events now
      $ vf flush --retry-now
        # clear the skipped sinks, then deliver
      $ vf flush --background
        # the form that the flush kick starts after a run

    Not built yet: a --sink option, pruning, and the HTTP and WakaTime sinks.
    """,
    "integrate" => """
    usage: vf integrate

    Opens or finds the review request of the topic that HEAD names, on the forge of origin, and reads its approval; it needs a passing gate attestation for HEAD and origin on GitHub, and a request that is not approved fails with exit 1. An approved topic is integrated locally: it is fast-forwarded into the branch its type integrates into (dev for a feature), that branch is pushed to origin, and the topic's remote and local branches, its worktree and its gitflow keys are removed, so a successful run deletes the topic's remote branch. It refuses with exit 2 and moves nothing when the target cannot fast-forward, the topic has uncommitted changes, or the topic is checked out in the main worktree; a failed push, merge or cleanup exits 1, and the steps before it stay done.

    Examples:
      $ vf integrate
        # open or find the review request of this topic, and integrate it once it is approved
      $ vf doctor
        # check the forge's login before the request is read, when a token is set

    Not built yet: the changelog and the bump record. The forge never merges the request.
    """,
    "publish" => """
    usage: vf publish TAG

    Uploads the files of dist/ to the forge release of TAG, through the forge of origin, replacing an asset that has the same name. When the forge has no release for TAG, it is created first, with the notes "vf release TAG", and an existing release is reused. It needs release.type set to forge; a missing or empty dist/ exits 2 before any forge request, and a refused create or upload fails with exit 1 as publish-failed, with the uploads before it kept.

    Examples:
      $ vf publish v1.2.0
        # create the release of v1.2.0 if it has none, then upload the files of dist/
      $ vf doctor
        # check the forge's login before the upload, when a token is set
    """,
    "push" => """
    usage: vf push

    Pushes a branch to its remote, once it is available. Until then vf refuses it by design, so no branch moves and nothing is recorded.

    Examples:
      $ vf push
        # refused: not available yet
      $ vf push origin main
        # refused too: the arguments do not change the answer

    Not available yet: vf refuses push with exit 2, before the spool opens or git runs, and git push is refused the same way.
    """,
    "finish" => """
    usage: vf finish

    Finishes a topic branch, once it is available. Until then vf refuses it by design, so no branch moves and nothing is recorded.

    Examples:
      $ vf finish
        # refused: not available yet
      $ vf finish feature/login-form
        # refused too: the arguments do not change the answer

    Not available yet: vf refuses finish with exit 2, and prints "vf finish: not available yet".
    """
  }

  @doc """
  Returns `{:ok, text}` with the help of the command `name`, the name that `Vf.Main` gives it, or
  `:error` when the command has no help.
  """
  @spec usage(String.t()) :: {:ok, String.t()} | :error
  def usage(name), do: Map.fetch(@texts, name)
end
