# vf_commit

The commit-message agents. `Vf.Commit.Agent.Claude`, `Vf.Commit.Agent.Codex` and `Vf.Commit.Agent.Agy` are stubs in this build: each reports its name, its binary and whether it needs a pseudo-terminal, and every call that can fail returns `{:error, {:not_available, message}}`. `Vf.Commit.PromptBuilder` builds an agent's prompt text as a pure function; a diff over 200 KB is summarised by file facts only. Version 0.1.0. Status: stub. The prompt builder is built, but only its tests call it, and `vf commit` exits 2 as a stub.

## Public entry points

- `Vf.Commit.Agent.Claude`, `Vf.Commit.Agent.Codex`, `Vf.Commit.Agent.Agy`: `name/0`, `binary/0`, `min_version/0` (always `nil`), `needs_pty/0`. `build/1` and `parse/1` refuse with `not_available`.
- `Vf.Commit.Stub`: the `use` macro that defines a stub agent from the `name`, `binary` and `needs_pty` options.
- `Vf.Commit.PromptBuilder.build/1`: the prompt text for a `Vf.Commit.Agent.Prompt`.

## Depends on

- `vf_interface`

## Used by

- `vf_cli` (`vf doctor` checks each agent's binary)

## Tests

`cd apps/vf_commit && mix test` (14 `test` declarations). Minimum coverage: 100 (`coveralls.json`, which skips `test/support/` and `lib/vf/commit/stub.ex`).

## Design

[design/specs/vf_interface/C18-vf_commit_agent.md](../../design/specs/vf_interface/C18-vf_commit_agent.md), the nearest document. It is marked "proposed", and no `design/vf_commit.md` exists.
