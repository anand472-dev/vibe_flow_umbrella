# vf_commit

The `commit` action and the commit-message agents. `Vf.Commit.Action` is a pipeline action (`vf commit`): it runs the quality gate, takes the message from `-m` or from an agent, and writes the commit, its attestation note and the `commit` event together. The agent is asked for consent before the staged diff leaves the process, and its message is reviewed before it is committed, unless `-y` skips the review.

`Vf.Commit.Agent.Exec` runs one agent command through `Vf.Exec`. stdin, a pseudo-terminal and an output file are not built (`Vf.Exec` refuses input), so those specs are refused. `Vf.Commit.Agent.Fake` is a scripted agent for tests. The `claude`, `codex` and `agy` adapters are stubs in this build (ADR-E11): each reports its name, binary and whether it needs a pseudo-terminal, and its `build/1` and `parse/1` refuse with `{:not_available, message}`. `Vf.Commit.PromptBuilder` builds an agent's prompt as a pure function; a diff over 200 KB is summarised by file facts only.

Version 0.1.0. Status: the commit action, the fake agent and the exec runner are built. The size gate of C09 is not: the quality layer has the check and test recipes only, so the gate is `Vf.Quality.Test`.

## Public entry points

- `Vf.Commit.Action`: `name/0`, `needs/0`, `mutation/0`, `preflight/1`, `act/1` (the route, under the policy of the repository), `run/2` (the flow, with an explicit action), `agent_key_allowed/1`.
- `Vf.Commit.Agent.Exec`: `run/3` (the runner seam) and `version/2` (the doctor probe).
- `Vf.Commit.Agent.Fake`: the scripted agent for tests.
- `Vf.Commit.Agent.Claude`, `Vf.Commit.Agent.Codex`, `Vf.Commit.Agent.Agy`: stubs, from `Vf.Commit.Stub`.
- `Vf.Commit.PromptBuilder.build/1`: the prompt text for a `Vf.Commit.Agent.Prompt`.
- `Vf.Commit.Argv`, `Vf.Commit.Diff`, `Vf.Commit.Message`, `Vf.Commit.Write` and `Vf.Commit.Confirm`: the steps of the action.

## Depends on

- `vf_interface` (the behaviours and the structs), `vf_config` (the policy), `vf_git` (the backend and `Vf.Exec`), `vf_ledger` (the attestation note), `vf_pipeline` (the event and the reflog), `vf_quality` (the gate), `vf_schema` (the event kinds) and `vf_sign` (the signed commit).
- Test only: `vf_testrepo`.

## Used by

- `vf` (routes `commit` through `Vf.Pipeline`).
- `vf_cli` (`vf doctor` checks each agent's binary).

## Tests

`cd apps/vf_commit && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/` and `lib/vf/commit/stub.ex`).

## Design

[design/specs/vf_interface/C18-vf_commit_agent.md](../../design/specs/vf_interface/C18-vf_commit_agent.md), the nearest document for the agent behaviour. The commit action (C19) and its exec and fake specs are in the sibling design set, and no `design/vf_commit.md` exists.
