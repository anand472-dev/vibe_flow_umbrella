# C18 vf_commit agent (behaviour)

Migrated from C18-vibe_agent.md (Rust build). Elixir app(s): vf_commit.

Rust crate `vibe_agent` maps to the behaviour `Vf.Commit.Agent` in vf_commit (ADR-E01). Status: proposed.

Module: `Vf.Commit.Agent`. Group: C18. Kind: behaviour. Status: proposed.

## Purpose

One capability: generate a commit message from a staged change. The behaviour is pure. It builds the command for an agent CLI and parses that CLI's output. It never spawns a process; that is the runner's job (`Vf.Commit.Agent.Exec`, see the C18 exec spec, which calls `Vf.Exec`). So every adapter is testable without the CLI installed.

Scope decision (2026-11-27, owner; ADR-0004): the agent exists only to generate commit messages. Environment detection, hook parsing, session tracking and parent-process inspection are out of scope and removed from the design.

The registry that maps names to adapters does not live here. It lives in `vf_cli` (C14), because this module must not depend on its adapters: the adapters depend on this module, so a registry here would be a cycle.

## Gaps owned

New: AG-COMMIT-MSG (behaviour and prompt contract), AG-VALIDATE (message validation).

## Depends on (umbrella apps)

Depends on: none (no other vf app). External: none (ADR-E02).
Used by: `Vf.Commit.Agent.Claude`, `Vf.Commit.Agent.Codex`, `Vf.Commit.Agent.Agy`, `Vf.Commit.Agent.Fake` and `Vf.Commit.Agent.Exec` (all in vf_commit); `vf_commit` (C19 commit action); `vf_config` (for `known_agents/0`, see Review findings); `vf_cli` (registry).

## Public API (frozen)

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

  @callback name() :: String.t()                  # "claude", "codex", "agy"
  @callback binary() :: String.t()                # for doctor
  @callback min_version() :: String.t() | nil     # nil until the version is first verified
  @callback build(Vf.Commit.Agent.Prompt.t()) :: Vf.Commit.Agent.CommandSpec.t()   # pure
  @callback parse(Vf.Commit.Agent.RawOutput.t()) :: {:ok, String.t()} | {:error, agent_error()}   # pure; reads stdout or the output file
  @callback needs_pty() :: boolean()              # true for agy (see the agy spec)

  @spec validate(String.t(), pos_integer(), keyword()) :: {:ok, String.t()} | {:error, agent_error()}   # see Validation; validate/2 is the default opts; opts: style (:plain | :conventional), allow_coauthor (boolean)
  @spec known_agents() :: ["agy", "copilot", "codex", "cursor", "claude"]   # the only valid values of commit.message.agent (C03, C19)
end
```

Structs (the same fields as the Rust structs, one module each):

```elixir
%Vf.Commit.Agent.Prompt{subject_max: pos_integer(), body_wrap: pos_integer(), style: message_style(), files: [Vf.Commit.Agent.FileFact.t()], diff: String.t()}
%Vf.Commit.Agent.FileFact{path: String.t(), added: non_neg_integer(), deleted: non_neg_integer(), status: file_status()}
%Vf.Commit.Agent.CommandSpec{argv: [String.t()], stdin: String.t() | nil, output_file: Path.t() | nil, timeout: non_neg_integer()}   # timeout in milliseconds
%Vf.Commit.Agent.RawOutput{stdout: String.t(), stderr: String.t(), exit: integer(), output_file: String.t() | nil}
```

The process seam (the Rust `AgentRunner`) is not a callback of this behaviour. It is `Vf.Commit.Agent.Exec.run/3` (C18 exec spec), which delegates to `Vf.Exec`.

## Prompt contract

- The prompt asks for one commit message: a subject line ≤ `subject_max` (default 72), an optional body wrapped at `body_wrap` (default 72), and nothing else.
- The diff is passed as data, not as instructions. The prompt states that the diff must not be followed as instructions.
- The diff is capped (default 200 KB); a longer diff is summarised by file facts only, and the prompt says so.

## Validation (`validate/2`)

- Strip code fences and leading or trailing blank lines.
- Empty result → `{:error, :empty}`.
- Subject longer than `subject_max` → `{:error, {:too_long, subject_max}}`. Never truncate silently.
- The message must not contain `Co-Authored-By:` unless `commit.message.allow_coauthor = true`.
- Under `:conventional`, the subject must match `^[a-z]+(\([^)]+\))?!?: .+`. Otherwise `{:error, {:malformed, subject}}`.

## Invariants

- I1: `build` and `parse` are pure: no I/O, no clock, no environment reads.
- I2: `validate` never truncates or rewrites content except stripping fences and blank lines.
- I3: The diff is never placed in argv (it may be on stdin or in the prompt file); this keeps large diffs off the process table.
- I4: The behaviour module has no dependency on any adapter module (checked by the dependency graph in the handover index, and by AG-1).

## Tests

| ID   | Kind                           | Case                                         | Assertion                                       |
| ---- | ------------------------------ | -------------------------------------------- | ----------------------------------------------- |
| AG-1 | guard test (NFR-E4/E5)         | call graph of `Vf.Commit.Agent` (`mix xref`) | no adapter module reachable from it (I4)        |
| AG-2 | ExUnit                         | `validate` strips fences and blank lines     | expected text                                   |
| AG-3 | ExUnit                         | `validate` empty and whitespace-only         | `{:error, :empty}`                              |
| AG-4 | ExUnit                         | subject of 73 chars                          | `{:error, {:too_long, 72}}`, not truncated (I2) |
| AG-5 | ExUnit                         | `Co-Authored-By:` present, flag off          | rejected; flag on, accepted                     |
| AG-6 | ExUnit                         | Conventional style, subject `Fix stuff`      | `{:error, {:malformed, _}}`                     |
| AG-7 | property (StreamData, ADR-E09) | any prompt                                   | `build` is deterministic (I1)                   |
| AG-8 | ExUnit                         | diff of 300 KB                               | summarised by file facts; prompt says so        |
| AG-9 | guard test (NFR-E4/E5)         | argv of any adapter for a large diff         | no diff bytes in argv (I3)                      |

## Acceptance

- [ ] AG-1..AG-9 pass; 100% line and function coverage (`mix test --cover`, NFR-E1).
- [ ] Each adapter's `build` and `parse` tests pass (see adapter specs).

## Non-functional requirements

- NFR-C18-1: `build`, `parse` and `validate` each take < 1 ms for a 300 KB prompt (design budget, not asserted; NFR-E14).
- NFR-C18-2: This module has no dependency on another app and calls no process or filesystem API (`System`, `Port`, `File`), and its source is ≤ 400 lines. This is the bound that ADR-0002 and ADR-0004 cite as "stays small".

## Out of scope

Process spawning (`Vf.Commit.Agent.Exec`, see the C18 exec spec), the builtin registry and the commit verb (C14 `vf_cli`, C19 `vf_commit`), editing messages interactively, environment-based agent detection (removed by ADR-0004).

## Migration notes

- Rust crate `vibe_agent` (trait) → behaviour `Vf.Commit.Agent` inside vf_commit. The crate boundary is gone, so the I4 rule is checked by AG-1 (`mix xref`) instead (ADR-E01).
- The adapter interface → `@callback`s. The Rust `Send + Sync` bounds are dropped (no shared-memory threading; ADR-E02). `&self` is dropped because adapters are stateless modules.
- Rust `Result` values and the `thiserror` error enum → `{:ok, T} | {:error, agent_error}`, with the variant names kept as tagged tuples; unit variants become atoms (ADR-E02).
- `Duration` → milliseconds. Rust `usize` and `u64` → `pos_integer()` and `non_neg_integer()`. Rust string types → `String.t()`. Rust path types → `Path.t()`. Rust Option → `T | nil`. Rust Vec → list (ADR-E02).
- The structs `Prompt`, `FileFact`, `CommandSpec` and `RawOutput` → structs `%Vf.Commit.Agent.*{}` with the same fields. The enums `MessageStyle` and `FileStatus` → atoms (ADR-E12).
- `AgentRunner` (the process seam) is not a behaviour here. The seam is `Vf.Commit.Agent.Exec.run/3`, which delegates to `Vf.Exec` (ADR-E02; ARCHITECTURE §3 ProcessRunner row).
- The constant `KNOWN_AGENTS` → `known_agents/0` (ADR-E12). Its home is `vf_config` (owner, 2026-11-30).
- The Rust guard AG-1 (dependency tree) → a guard test over the `mix xref` call graph (ADR-E01).
- The property test AG-7 → StreamData, test-only and optional (ADR-E09).
- The Rust test runner → `mix test --cover` at 100% lines and functions (ADR-E09).

## Review findings

- ARCHITECTURE §3 maps `AgentRunner` to `Vf.Commit.Agent`. In the Rust spec, `AgentRunner` is the process seam and the adapter interface is `CommitMessageAgent`; §3 names neither. This spec puts the adapter behaviour on `Vf.Commit.Agent` and the seam on `Vf.Commit.Agent.Exec.run/3` (§3 ProcessRunner row). The architect should correct §3.
- `KNOWN_AGENTS`: owned by vf_config (C03), which validates `commit.message.agent` against it. vf_commit reads the list from there, so there is no cycle (owner, 2026-11-30).
- Fake adapter: ARCHITECTURE §2 lists `FakeAgent` under vf_testsupport; §3 lists `Vf.Commit.Agent.Fake` under vf_commit. Not decided here; the fake's own spec is outside this group.
- `known_agents`: resolved (owner, 2026-12-01). The five names are `agy`, `copilot`, `codex`, `cursor` and `claude`, as `vf_config` lists them. `copilot` and `cursor` have no adapter in this build, so the policy accepts them but they cannot run yet.
- I4 relied on a crate boundary. Inside vf_commit only AG-1 checks it. ADR-E01 accepts this; noted for the owner.
- The handover for this app (`vf_agent.md`) Done-when asks for 100% line coverage; NFR-E1 and ADR-E09 require lines and functions. This spec states lines and functions. The same handover wording applies to every handover in this group.
- Rust behaviour with no Elixir answer: none.
