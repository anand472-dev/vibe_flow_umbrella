# vf_cli: design

Status: design and code, 2026-12-04. Covers `vf doctor`, the doctor command of the C14 spec. The command modules of vf_cli are built in `apps/vf_cli`, and the entry point `vf` (`apps/vf`, `Vf.Main`) is built and routes them (§1). The other commands are not designed here. `Vf.CLI.Doctor.main/4` is the doctor's seam, and it returns the exit code, stdout and stderr.

Sources: the doctor design is built in `apps/vf_cli` (`lib/vf/cli/doctor.ex` and its tests). Where this design differs from the first draft, §7 says so and gives the reason.

## 1. Purpose and scope

`vf doctor` reports the state of the tools, the repository, the policy, the delivery settings and the forge, one line per check. It changes nothing on disk, and it makes a network request only with `--probe`.

- Owner: vf_cli (ARCHITECTURE §1 gives vf_cli → vf_config and vf_git for doctor).
- The forge checks add vf_repo. The commit-agent check adds vf_commit.
- Doctor reads the policy through vf_config. It never resolves policy itself.

### Scope of vf_cli (2026-12-04)

vf_cli is a library (ARCHITECTURE §1 and §4, changes of 2026-12-03). It holds the command modules, and the entry app `vf` (`Vf.Main`, `apps/vf`, the escript entry point) routes each argv to them. The built command modules are:

| Command                     | Module                                    | Notes                                                   |
| --------------------------- | ----------------------------------------- | ------------------------------------------------------- |
| `doctor`                    | `Vf.CLI.Doctor`                           | this document, §2 to §10                                |
| `overview`                  | `Vf.CLI.Overview`                         | reads only; the repository view of the flow (§10)       |
| `add`, `unstage`            | `Vf.CLI.Add`, `Vf.CLI.Unstage`            | pipeline actions                                        |
| `worktree`                  | `Vf.CLI.Worktree`                         | reads only                                              |
| `git`                       | `Vf.CLI.Git`                              | runs git through the wrapper and refuses `push` (§10)   |
| `policy list`, `policy get` | `Vf.CLI.Policy.List`, `Vf.CLI.Policy.Get` | `set`, `add` and `unset` are refused by `Vf.CLI.Policy` |
| `tag --check`               | `Vf.CLI.Tag`                              | other `tag` forms are refused by `Vf.CLI.Tag.refuse/1`  |
| `completion`                | `Vf.CLI.Completion`                       | prints the completion script                            |
| `shell-init`                | `Vf.CLI.ShellInit`                        | prints the shell function                               |
| `debug event`               | `Vf.CLI.Debug.Event`                      | records a debug event                                   |

The flow commands (`init`, `clone`, `start`, `status`, `log`, `delete`, `rename`, `promote`) are in vf_flow as `Vf.Flow.*`, and `vf` routes them too. `vf` also answers `help` and `version`, refuses `push` and `finish` as "not available yet", and answers the other commands of ADR-E11 (`commit`, `test`, `sync`, `integrate`, `publish`, `rebase`, `update`, `flush`) with exit 2 and "not available in this build". Each command's `-h` or `--help` prints its usage and runs nothing.

## 2. Usage

```
vf doctor [--probe]
```

`--probe` is the only option. Any other argument is a usage error: exit 2, with the usage line on stderr and nothing on stdout.

## 3. Output

- One line per check, in the order of §5, on stdout.
- A line starts with its label, then a space, then its text: `PASS`, `WARN` or `FAIL`.
- No token value is ever printed (DR-I3). A refusal names the variable, never its value.
- No colour codes. The text is the same whether or not stdout is a terminal.

## 4. Exit codes

| Code | When                                                                                                     |
| ---- | -------------------------------------------------------------------------------------------------------- |
| 0    | No check FAILs.                                                                                          |
| 1    | At least one check FAILs.                                                                                |
| 2    | A usage error (§2).                                                                                      |
| 127  | A required tool is not on PATH: git always, and just when a recipe is named or a justfile exists (§5.1). |

- 127 is the only place a missing tool gives that code (R7).
- WARN never changes the exit code (DR-I6).
- When git is missing, doctor prints that one FAIL line and exits 127 at once. Nothing else can run without git.
- When a required tool is missing (127) and another check FAILs, the exit code is 127 (D-doctor-exit).

## 5. Checks

Checks run in the order below. Each check is independent of the others, except where a rule says otherwise (DR-I5).

### 5.1 Tools

- **git.** On PATH, and version 2.54 or later. Missing: FAIL, exit 127. Older: FAIL. The version comes from `git --version`, run through `Vf.Exec` (vf_git).
- **just.** Required when a recipe is named, or a justfile exists at the repository root. A recipe is named when a `just.*` key comes from a layer other than the default. Required and missing: FAIL, exit 127. Version below 1.58: FAIL. A version that cannot be read: WARN.
- **Forge CLI.** Only when `forge.transport` resolves to `cli` (§5.5). It is on PATH at its minimum version. Missing or older: WARN in this build (§7).
- **Commit-message agent.** Only when `commit.message.agent` is set. In this build each agent is a stub, so the line is WARN, and PATH is not checked (§7).

### 5.2 Repository

- A repository root is found from the working directory with `Vf.Git.Wrapper.root/1`: PASS `repository <root>`.
- Outside a repository: WARN `not inside a git repository; the repository policy is not read`. The policy is still loaded, with the defaults and the user file.
- A `.git` entry exists in this directory or a parent, but git cannot read it: FAIL `cannot read the git repository at <dir>; its policy is not checked`. The policy checks are then skipped.

### 5.3 Policy

- The policy loads through `Vf.Config.load/3`, with the repository root, the user file (`Vf.Config.user_file/1`) and the environment.
- A load error is FAIL with the error text (D-doctor-policy). The text names the file and the key, as vf_config §14 requires.
- A load succeeds: PASS `policy <fingerprint>`, where the fingerprint is `Vf.Config.fingerprint/1`.
- Each policy warning: WARN `policy: <warning>`.
- Inside a repository with no namespace: WARN `repository has no namespace; the user file and runtime variables are not read` (D-doctor-namespace).

### 5.4 Delivery

- **Sinks.** `Vf.Config.sinks/1` reads the user file. Each sink is PASS `sink <key> (<kind>)`. Each warning, such as an unsupported kind, is WARN.
- **Transporter sinks.** A sink of kind `transporter` declares an argv list, `command`, in the user file (§8.1). The first word must be on PATH: missing is FAIL `transporter sink <key>: command <name> is not on PATH`. A sink with no valid `command` makes `Vf.Config.sinks/1` fail: doctor prints one FAIL `sinks: <key>: a transporter sink needs a command: a non-empty list of strings`, and lists no other sink (D-doctor-sink-shape). Every transporter sink also gets WARN `transporter sink <key>: the live transporter is not built in this build`.
- **Delivery backlog.** The sinks' queue is not built in this build (`vf flush` is a stub), so the backlog is not read. The spool (`vf_spool`) is built. One WARN: `delivery backlog: not built in this build`.
- **Delivery daemon.** The delivery daemon is outside this repository. One WARN: `delivery daemon: not built in this build`.

### 5.5 Forge

These checks run only when the policy loaded, the repository has a remote named `origin`, and the remote is a forge that detection recognises. Otherwise there are no forge lines.

1. The URL of the `origin` remote is read with `Vf.Forge.Wrapper.remote_url/1`, which reads it through `Vf.Git.Wrapper`. It is parsed with `Vf.Forge.parse_remote/1`.
2. The flavour is detected with `Vf.Forge.detect/2`. The hint is `Vf.Forge.flavour_from_name/1` of `forge.flavour`, so the policy wins over the known hosts.
3. The adapter for the flavour is looked up in the registry (§8.2).
   - No adapter registered: WARN `forge <host>: no <flavour> adapter is registered; not checked`.
   - A stub adapter: WARN `forge <host>: the <flavour> adapter is not built in this build; not checked` (D-doctor-stub).
4. **Forge CLI** (only when `forge.transport` is `cli`). The adapter's CLI binary and minimum version come from its `cli/0` function (§8.2). The binary is searched on PATH, and its `--version` is compared with the minimum. Missing: WARN `forge <host>: <binary> is not on PATH; install <binary> <minimum> or later`. Older: WARN `forge <host>: <binary> <version> is older than the minimum <minimum>`. The cli transport is not built (it refuses every call), so this line reports what the transport will need, and nothing runs through the CLI yet (D-doctor-cli).
5. **Token** (only when `forge.transport` is `api`). The variable is `forge.token_env` (default `VF_FORGE_TOKEN`). Unset or empty: FAIL `<name> is not set; the api transport for <host> needs a token`. Set: PASS `<name> is set for <host>`. No token line is printed for the cli transport, because the forge CLI reads its own credentials (D-doctor-token).
6. **Probe** (only with `--probe`). The probe makes one GET of the auth endpoint through the api transport, whatever `forge.transport` says (vf_interface §5.5). The adapter's `auth_probe/2` makes it, with the token value doctor read from its environment (D-doctor-probe-token). A probe for a stub adapter is WARN `forge <host>: the auth probe is not built in this build`. A refusal is FAIL `forge <host> refused the token in <name>`. Any other failure is FAIL with the adapter's message, which never holds a token.
   - Without `--probe`, no network request is made (DR-I2).

### 5.6 Summary

Nothing is printed after the last check. The exit code is decided by §4.

## 6. Invariants

- DR-I1: doctor writes nothing. It creates no file, removes no lock, and changes no configuration.
- DR-I2: doctor makes a network request only with `--probe`, and only for the auth probe.
- DR-I3: no token value appears in any line, in an error, or in a log (F-I3, R4).
- DR-I4: every tool runs through `Vf.Exec`, with the cleared environment, and PATH is searched in the environment doctor was given, not in the process's own PATH. Tests control PATH through that environment. The git calls of the repository and policy reads get that PATH through the backend handle (vf_interface §4.2): `Vf.Git.Backend.handle(path, env)`. Only `PATH` reaches git, so the tokens in the environment never reach a git process.
- DR-I5: a failed check does not stop the others. The two exceptions are a missing git (§4), and an unreadable repository, which skips the policy checks (§5.2).
- DR-I6: WARN lines never change the exit code.

## 7. Changes from the first draft

| Point                               | First draft   | This design     | Reason                                                                                                                        |
| ----------------------------------- | ------------- | --------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| Exit 127 for a missing just         | Exit 1        | 127             | R7 gives 127 for a missing required tool, so the first draft was at fault (D-doctor-127).                                     |
| Namespace absent in a repository    | FAIL          | WARN            | vf_config §8: a namespace is optional, and the defaults apply without one (D-doctor-namespace).                               |
| Policy error                        | FAIL, exit 1  | FAIL, exit 1    | vf_config §14 says config errors exit 2 for its own commands. A doctor run is a report, so it fails with 1 (D-doctor-policy). |
| Token missing for the cli transport | FAIL          | No line         | The forge CLI reads its own credentials. Only the api transport needs `VF_FORGE_TOKEN` (D-doctor-token).                      |
| Forge CLI missing, this build       | FAIL or WARN  | WARN            | The cli transport is a stub and refuses every call, so a missing CLI does not break anything that runs (D-doctor-cli).        |
| Adapters                            | Real adapters | Stubs           | ADR-E11 (the forge adapters are stubs). A stub is never a FAIL (D-doctor-stub).                                               |
| Queue and delivery daemon           | Checked       | WARN, not built | Neither is built in this build (§5.4). The spool itself is built (vf_spool).                                                  |
| git-flow line                       | None          | None            | Git-flow is not checked by doctor. The flow keys are validated by vf_config at load (D-doctor-no-gitflow).                    |

## 8. Changes needed in other apps

These are the calls doctor makes into other apps. Checked on 2026-12-04, each one exists in the code: `Vf.Config.value/2`, `namespace/1` and `sinks/1`; `Vf.Forge.Registry.lookup/2`; `remote_url/1` of `Vf.Forge.Wrapper`; `root/1` of `Vf.Git.Wrapper`; and, in the adapter stubs, `cli/0` and `auth_probe/2`. The agent's `binary/0` is in the commit-agent behaviour (vf_interface §7).

### 8.1 vf_config

- `Vf.Config.value/2` returns the tagged value of a key in a policy, or `nil` when it is unset. Doctor reads `just.*`, `commit.message.agent`, `forge.flavour`, `forge.token_env`, `forge.transport` and the namespace this way. The namespace is read with `Vf.Config.namespace/1`.
- Transporter sink declarations carry `command`, an argv list of strings, in the user file. `Vf.Config.sinks/1` checks its shape: a list of strings, non-empty for a `transporter` sink. The sink's other fields are unchanged.

### 8.2 vf_repo

- `Vf.Forge.Registry.lookup/2` returns `{:ok, adapter}` for a flavour, or `{:error, {:unsupported, message}}` when none is registered.
- The adapter's plain contract (not a callback) gains two functions:
  - `cli/0` returns `{binary, minimum_version}`. The values are GitHub `{"gh", "2.93.0"}`, Gitea and Forgejo `{"tea", "0.16.0"}`, and GitLab `{"glab", "1.0.0"}`. The last is a placeholder (§11).
  - `auth_probe/2` takes the adapter's handle state and the token value, and returns `:ok` or `{:error, forge_error()}`. The token is an argument, not read from the handle, so the adapter never reads the process environment (D-doctor-probe-token).
- Every stub returns its `cli/0` value, and `{:error, {:not_available, _}}` from `auth_probe/2`. A stub is therefore recognised by its refusal, not by a flag.

### 8.3 vf_commit

- Every agent has `binary/0` and `needs_pty/0` (already in the stubs). Doctor reads `binary/0` for the agent's PATH check, where the agent is built.

### 8.4 vf_git

- `Vf.Git.Wrapper.root/1` (already built) serves the repository check. The origin URL is read through `Vf.Forge.Wrapper.remote_url/1` (§5.5 step 1), which uses `Vf.Git.Wrapper`.

## 9. Tests

Each check is tested with a PATH the test controls, a temporary repository, and a fake registry.

| Case                                                                              | Scope       |
| --------------------------------------------------------------------------------- | ----------- |
| git missing from PATH exits 127 and prints one FAIL line                          | §4          |
| git older than 2.54 is FAIL                                                       | §5.1        |
| just missing and required exits 127; just missing and not required prints nothing | §5.1        |
| a justfile at the root makes just required                                        | §5.1        |
| a commit agent set in policy is WARN, and its PATH is not checked                 | §5.1        |
| outside a repository is WARN, and the policy still loads                          | §5.2        |
| a `.git` that git cannot read is FAIL, and the policy checks are skipped          | §5.2        |
| a policy error is FAIL with exit 1, and names the file and the key                | §5.3        |
| no namespace in a repository is WARN                                              | §5.3        |
| a transporter sink whose command is not on PATH is FAIL                           | §5.4        |
| a transporter sink with no command is FAIL                                        | §5.4        |
| the spool and delivery daemon lines are WARN                                      | §5.4        |
| no origin remote, or a remote that is not a forge, prints no forge lines          | §5.5        |
| `forge.transport = api` with no token is FAIL, naming the variable                | §5.5        |
| `forge.transport = cli` prints no token line                                      | §5.5        |
| a stub adapter is WARN and never FAIL                                             | §5.5        |
| `--probe` absent makes no request, and `--probe` present calls the probe once     | §5.5, DR-I2 |
| no token value appears in any output, for any check                               | DR-I3       |
| an unknown argument is a usage error with exit 2                                  | §2          |
| doctor creates no file and removes no lock                                        | DR-I1       |

## 10. Decisions

| ID                   | Decision                                                                                                                                                                                                                                              |
| -------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| D-doctor-127         | 127 for a missing git, and for a missing just when required.                                                                                                                                                                                          |
| D-doctor-policy      | A policy load error is FAIL, and the exit code is 1.                                                                                                                                                                                                  |
| D-doctor-namespace   | No namespace in a repository is WARN.                                                                                                                                                                                                                 |
| D-doctor-token       | The token check runs only for the api transport.                                                                                                                                                                                                      |
| D-doctor-cli         | The forge CLI is checked on PATH and by version. A missing or old one is WARN, because the cli transport is not built and nothing runs through the CLI yet.                                                                                           |
| D-doctor-exit        | A missing required tool (127) outranks a FAIL (1). The order is 127, then 1, then 0.                                                                                                                                                                  |
| D-doctor-sink-shape  | A transporter sink without a valid `command` fails the whole sinks load. Doctor prints one FAIL for it, and no other sink.                                                                                                                            |
| D-doctor-probe-token | `auth_probe/2` takes the token value as an argument. The adapter never reads the process environment.                                                                                                                                                 |
| D-doctor-wrapper     | The wrapper transport gets no forge line. It runs git-level calls only (access.ex).                                                                                                                                                                   |
| D-doctor-stub        | A stub adapter is WARN and never FAIL, and it is recognised by its `not_available` refusal.                                                                                                                                                           |
| D-doctor-probe       | In this build, the probe is WARN, because no flavour has an auth endpoint yet.                                                                                                                                                                        |
| D-doctor-backlog     | The delivery queue and the delivery daemon are WARN, not built.                                                                                                                                                                                       |
| D-doctor-no-gitflow  | Doctor does not check git-flow.                                                                                                                                                                                                                       |
| D-doctor-read-only   | Doctor writes nothing, removes nothing, and makes no request without `--probe`.                                                                                                                                                                       |
| D-status-overview    | `vf status` is the topic-branch status. The repository view (the checked-out branch, the changes and the upstream) is in `vf overview`. Settled by the owner, 2026-12-04.                                                                             |
| D-init-master        | `vf init` starts a new `master` at the commit that the remote's default branch names (`refs/remotes/origin/HEAD`, which a clone keeps). Without one, it starts at HEAD. `dev` starts from `master` (vf_config D37). Settled by the owner, 2026-12-04. |
| D-git-pass-through   | `vf git` runs git through the wrapper backend, and refuses `push` before the spool opens (vf_config D9). Settled by the owner. Recorded as vf_config D9, 2026-12-03.                                                                                  |

## 11. To confirm

- The name and shape of the transporter sink's `command` field (§8.1).
- Whether the minimum versions (git 2.54, just 1.58) are the ones this build should require. Both are installed on the development machine.
- The forge CLI minimum versions come from the adapter code: `tea` 0.16.0 for Gitea and Forgejo, and `gh` 2.93.0 for GitHub, as `cli/0` returns them (§8.2). The GitLab value (`glab` 1.0.0) has no source yet. It needs one before the GitLab adapter is built.
