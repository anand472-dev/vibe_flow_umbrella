# vf_commit

The `commit` action and the commit-message agents. `Vf.Commit.Action` (`vf commit`) runs the quality gate, takes the message from `-m` or from an agent, and writes the commit, its attestation note and the `commit` event together. An agent is asked for consent before the staged diff leaves the process, and its message is reviewed before it is committed, unless `-y` skips the review. `Vf.Commit.Agent.Exec` runs one agent command through `Vf.Exec`, and `Vf.Commit.Agent.Fake` is a scripted agent for tests. The claude, codex and agy adapters are stubs in this build. Version 0.1.0. Status: built for the action, the fake agent and the exec runner.

## Public entry points

- `Vf.Commit.Action`: `name/0`, `needs/0`, `mutation/0`, `preflight/1` and `act/1` (the route, under the repository's policy), `run/2` (the flow, with an explicit action), and `agent_key_allowed/1`.
- `Vf.Commit.Agent.Exec`: `run/3`, the runner for one agent command. It refuses a command that needs stdin, a pseudo-terminal or an output file. `version/2` is the probe that `vf doctor` uses.
- `Vf.Commit.Agent.Fake`: a scripted agent for tests.
- `Vf.Commit.Agent.Claude`, `Vf.Commit.Agent.Codex` and `Vf.Commit.Agent.Agy`: stubs, built with `Vf.Commit.Stub`. Each names its binary and says whether it needs a pseudo-terminal, and its `build/1` and `parse/1` refuse with `{:not_available, message}`.
- `Vf.Commit.PromptBuilder.build/1`: the prompt for a `Vf.Commit.Agent.Prompt`. A diff of more than 200 KB is replaced by the facts of each file.
- `Vf.Commit.Argv`, `Vf.Commit.Diff`, `Vf.Commit.Message`, `Vf.Commit.Write` and `Vf.Commit.Confirm`: the steps of the action (the arguments, the staged diff, the message, the commit with its note, and the terminal prompts for consent and review).

## Depends on

- `vf_interface`, `vf_config`, `vf_git`, `vf_ledger`, `vf_pipeline`, `vf_quality`, `vf_schema`, `vf_sign`
- Test only: `vf_testrepo`

## Used by

- `vf`, `vf_cli`

## Tests

`cd apps/vf_commit && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/` and `lib/vf/commit/stub.ex`).

## Design

[vf_commit.md](../../design/vf_commit.md) covers the agent behaviour, whose callbacks are in `vf_interface`. Its adapters are stubs in this build. The commit action has no design document of its own; [ARCHITECTURE.md](../../design/ARCHITECTURE.md) section 6 gives the flow of a state-changing command.
