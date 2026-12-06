# vf_config

Resolves the policy for a repository. The sources, from lowest to highest precedence, are the built-in defaults, the user file, the repository policy file (JSON), the `vf.*` keys in git config, `.env` and the process environment. A repository file can lock keys against the three highest sources. Every value is validated, and the result has a fingerprint (`sha256:` and 16 hex digits). The app reads files and git through a `Vf.Git.Backend` module, and it starts no process. Version 0.1.0. Status: built.

## Public entry points

- `Vf.Config.load/3`: `load(repo_root, user_file, env)`, with `repo_root` `nil` outside a repository. Returns `{:ok, Vf.Config.Loaded}`, the policy with its warnings, or `{:error, reason}`. Git is read through the backend that `Vf.Git.impl(:wrapper)` returns.
- `Vf.Config.namespace/2`: the repository's namespace (`vf.namespace`).
- `Vf.Config.sinks/1`: the delivery sinks declared in the user file, with their warnings.
- `Vf.Config.user_file/1`: the user file path, from the environment.
- `Vf.Config.value/2`, `source_of/2` and `keys_in/1`: the value of a key in a resolved policy, the source that supplied it, and the sorted keys.
- `Vf.Config.git_backend/2`: `:wrapper` or `:cli` for a command. `vf git` always gets `:wrapper`.
- `Vf.Config.forge_transport/2`: `:cli`, `:api` or `:wrapper` for a command.
- `Vf.Config.fingerprint/1`: the fingerprint of a policy.

## Depends on

- `vf_interface`, `vf_git`
- Test only: `vf_testrepo`

## Used by

- `vf_cli`, `vf_commit`, `vf_composite`, `vf_delivery`, `vf_flow`, `vf_pipeline`, `vf_quality`, `vf_release`

## Tests

`cd apps/vf_config && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`). Its fixtures are in `test/fixtures/`.

## Design

[vf_config.md](../../design/vf_config.md) covers the policy: the key table, the layers and their load order, the policy files, the runtime variables, the sinks loader and the fingerprint.
