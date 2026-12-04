# vf_commit: design

Status: proposed, as the C18 spec states it. Adapters are stubs in this build and refuse calls as not available (vf_interface §7.3 and §17). The Design sections below are taken from the C18 spec, which is their source.

## C18 spec: vf_commit

Module: `Vf.Commit.Agent`, kind behaviour. The behaviour module is defined in [vf_interface](vf_interface.md) §7 and lives in the vf_interface app. Its adapters (`Vf.Commit.Agent.Claude`, `Codex`, `Agy`, `Fake` and the `Exec` runner) are in vf_commit.

### Purpose

One capability: generate a commit message from a staged change. The behaviour is pure. It builds the command for an agent CLI and parses that CLI's output. It never spawns a process; that is the runner's job (`Vf.Commit.Agent.Exec`, which calls `Vf.Exec`). So every adapter is testable without the CLI installed. Adapters are stateless modules.

Scope decision (2026-11-27, owner): the agent exists only to generate commit messages. Environment detection, hook parsing, session tracking and parent-process inspection are out of scope and removed from the design.

The registry that maps names to adapters does not live here. It lives in C14 (vf_cli), because this module must not depend on its adapters: the adapters depend on this module, so a registry here would be a cycle.

### Depends on and used by

Depends on: no other vf app (ADR-E02: no runtime dependencies beyond the standard library).

Used by: `Vf.Commit.Agent.Claude`, `Vf.Commit.Agent.Codex`, `Vf.Commit.Agent.Agy`, `Vf.Commit.Agent.Fake` and `Vf.Commit.Agent.Exec` (all in vf_commit); the commit action in vf_commit (C19 (vf_commit)); vf_config, which validates `commit.message.agent` against the known-agent list ([vf_config](vf_config.md) §11.1); and vf_cli, which holds the registry (C14 (vf_cli)).

### Public API

```elixir
defmodule Vf.Commit.Agent do
  @type message_style :: :conventional | :plain
  @type file_status :: :added | :modified | :deleted | :renamed
  @type agent_error ::
          {:unknown, String.t()}
          | :empty
          | {:malformed, String.t()}
          | {:too_long, limit :: pos_integer()}
          | {:exit, code :: integer(), stderr_tail :: String.t()}
          | {:not_found, binary :: String.t()}
          | {:timeout, after_ms :: non_neg_integer()}
          | {:io, String.t()}

  @callback name() :: String.t()                  # "claude", "codex", "agy", "copilot", "cursor"
  @callback binary() :: String.t()                # for doctor
  @callback min_version() :: String.t() | nil     # nil until the version is first verified
  @callback build(Vf.Commit.Agent.Prompt.t()) :: Vf.Commit.Agent.CommandSpec.t()   # pure
  @callback parse(Vf.Commit.Agent.RawOutput.t()) :: {:ok, String.t()} | {:error, agent_error()}   # pure; reads stdout or the output file
  @callback needs_pty() :: boolean()              # true for agy; its pseudo-terminal mode is deferred (ADR-E11)

  @spec validate(String.t(), pos_integer(), keyword()) :: {:ok, String.t()} | {:error, agent_error()}   # see Validation; validate/2 is the default opts; opts: style (:plain | :conventional), allow_coauthor (boolean)
end
```

Each stub refuses calls with `{:error, {:not_available, message}}`. The `{:not_available, message}` variant of `agent_error()` is added by [vf_interface](vf_interface.md) §17.

Structs (one module each):

```elixir
%Vf.Commit.Agent.Prompt{subject_max: pos_integer(), body_wrap: pos_integer(), style: message_style(), files: [Vf.Commit.Agent.FileFact.t()], diff: String.t()}
%Vf.Commit.Agent.FileFact{path: String.t(), added: non_neg_integer(), deleted: non_neg_integer(), status: file_status()}
%Vf.Commit.Agent.CommandSpec{argv: [String.t()], stdin: String.t() | nil, output_file: Path.t() | nil, timeout: non_neg_integer()}   # timeout in milliseconds
%Vf.Commit.Agent.RawOutput{stdout: String.t(), stderr: String.t(), exit: integer(), output_file: String.t() | nil}
```

The process seam is not a callback of this behaviour. It is `Vf.Commit.Agent.Exec.run/3`, which delegates to `Vf.Exec`.

Adapters in this build ([vf_interface](vf_interface.md) §7.3):

| Name      | Status in this build                                                           |
| --------- | ------------------------------------------------------------------------------ |
| `claude`  | stub; the commit exits 2                                                       |
| `codex`   | stub; the commit exits 2                                                       |
| `agy`     | stub; the commit exits 2; needs a pseudo-terminal, which is deferred (ADR-E11) |
| `copilot` | no adapter; policy accepts it, so it cannot run                                |
| `cursor`  | no adapter; policy accepts it, so it cannot run                                |

### Prompt contract

- The prompt asks for one commit message: a subject line ≤ `subject_max` (default 72), an optional body wrapped at `body_wrap` (default 72), and nothing else.
- The diff is passed as data, not as instructions. The prompt states that the diff must not be followed as instructions.
- The diff is capped (default 200 KB); a longer diff is summarised by file facts only, and the prompt says so.

### Validation (`validate/2`)

- Strip code fences and leading or trailing blank lines.
- Empty result → `{:error, :empty}`.
- Subject longer than `subject_max` → `{:error, {:too_long, subject_max}}`. Never truncate silently.
- The message must not contain `Co-Authored-By:` unless `commit.message.allow_coauthor = true`.
- Under `:conventional`, the subject must match `^[a-z]+(\([^)]+\))?!?: .+`. Otherwise `{:error, {:malformed, subject}}`.

### Invariants

- I1: `build` and `parse` are pure: no I/O, no clock, no environment reads.
- I2: `validate` never truncates or rewrites content except stripping fences and blank lines.
- I3: The diff is never placed in argv (it may be on stdin or in the prompt file); this keeps large diffs off the process table.
- I4: The behaviour module has no dependency on any adapter module (checked by AG-1).

### Tests

| ID   | Kind                               | Case                                     | Assertion                                       |
| ---- | ---------------------------------- | ---------------------------------------- | ----------------------------------------------- |
| AG-1 | guard test (`mix xref` call graph) | call graph of `Vf.Commit.Agent`          | no adapter module reachable from it (I4)        |
| AG-2 | ExUnit                             | `validate` strips fences and blank lines | expected text                                   |
| AG-3 | ExUnit                             | `validate` empty and whitespace-only     | `{:error, :empty}`                              |
| AG-4 | ExUnit                             | subject of 73 chars                      | `{:error, {:too_long, 72}}`, not truncated (I2) |
| AG-5 | ExUnit                             | `Co-Authored-By:` present, flag off      | rejected; flag on, accepted                     |
| AG-6 | ExUnit                             | Conventional style, subject `Fix stuff`  | `{:error, {:malformed, _}}`                     |
| AG-7 | property (StreamData, ADR-E09)     | any prompt                               | `build` is deterministic (I1)                   |
| AG-8 | ExUnit                             | diff of 300 KB                           | summarised by file facts; prompt says so        |
| AG-9 | guard test                         | argv of any adapter for a large diff     | no diff bytes in argv (I3)                      |

AG-7 is a property test using StreamData, which is test-only and optional (ADR-E09).

### Non-functional requirements

- NFR-C18-1: `build`, `parse` and `validate` each take < 1 ms for a 300 KB prompt. This is a design budget, not asserted by a test.
- NFR-C18-2: This module has no dependency on another app and calls no process or filesystem API (`System`, `Port`, `File`), and its source is ≤ 400 lines. The 400-line bound keeps the module small.

### Acceptance

- [ ] AG-1..AG-9 pass, and the app meets its coverage threshold for lines and functions (`mix test --cover`). The threshold is set per project ([vf_config](vf_config.md) D18; [ADR-E09 amendment](DECISIONS.md)).
- [ ] Each adapter's `build` and `parse` tests pass.

### Out of scope

Process spawning (`Vf.Commit.Agent.Exec`, which delegates to `Vf.Exec`), the adapter registry and the commit verb (C14 (vf_cli), C19 (vf_commit)), editing messages interactively, and environment-based agent detection (removed by the scope decision above).

### Gaps

- Owned by this spec (new): the behaviour and its prompt contract, and message validation.
- The spec does not settle where the fake adapter lives. The code has it as `Vf.Commit.Agent.Fake` in vf_commit.
- I4 (the behaviour depends on no adapter) is checked by the guard test AG-1 only. ADR-E01 accepts this.
- The pseudo-terminal mode that agy needs is deferred (ADR-E11), so its tests do not run in this build.

### Decisions

- Scope (2026-11-27, owner): the agent only generates commit messages. See Purpose.
- Known agents (owner, 2026-11-30; resolved 2026-12-01): the list is owned by [vf_config](vf_config.md) §11.1. `known_agents/0` is not part of this behaviour; the commit app reads the list from vf_config, so there is no cycle. The five names are `agy`, `copilot`, `codex`, `cursor` and `claude`. The policy accepts `copilot` and `cursor`, but they cannot run yet.
