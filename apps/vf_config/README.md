# vf_config

Resolves the policy for a repository. The layers, from lowest to highest precedence, are the built-in defaults, the user file, the repository policy file (JSON), the local `vf.*` keys in git config, `.env`, and the process environment. Every value is validated, and the result has a fingerprint (`sha256:` and 16 hex digits). The app reads files and git through `Vf.Git.Backend`, and it starts no process. Version 0.1.0. Status: built.

## Public entry points

- `Vf.Config.load/3`: `load(repo_root, user_file, env)`, with `repo_root` `nil` outside a repository. Returns `{:ok, Vf.Config.Loaded}` (the policy and its warnings) or `{:error, reason}`. Git is read through `Vf.Git.Wrapper`.
- `Vf.Config.namespace/2`: reads the repository's namespace (`vf.namespace`).
- `Vf.Config.sinks/1`: the delivery sinks declared in the user file, with their warnings.
- `Vf.Config.user_file/1`: the user file path, from the environment.
- `Vf.Config.value/2`, `source_of/2`, `keys_in/1`: the value of a key in a resolved `Vf.Config.Policy`, the layer that supplied it, and the sorted keys.
- `Vf.Config.git_backend/2`: `:wrapper` or `:cli` for a command. `vf git` always gets `:cli`.
- `Vf.Config.forge_transport/2`: `:cli`, `:api` or `:wrapper` for a command.
- `Vf.Config.fingerprint/1`: the fingerprint of a policy.

## Depends on

- `vf_interface`, `vf_git`

## Used by

- `vf_cli`, `vf_flow`, `vf_pipeline`

## Tests

`cd apps/vf_config && mix test` (187 `test` declarations). Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[design/vf_config.md](../../design/vf_config.md).
