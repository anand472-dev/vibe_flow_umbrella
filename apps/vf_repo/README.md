# vf_repo

The forge access of `vf`. `Vf.Forge.Access.divert/4` sends each forge call to one transport: the git-level wrapper (over `vf_git`), the api transport (one HTTP request, made with OTP's `:httpc`), or the cli transport, which is a stub. The app also holds the adapter registry and the forge adapters. The GitHub adapter is built on the api transport. The Gitea, Forgejo and GitLab adapters are stubs, and each callback that can fail returns `{:error, {:not_available, _}}`. Version 0.1.0. Status: built, with stubs.

## Public entry points

- `Vf.Forge.Access.divert/4`: `divert(command, transport_for, operation, handlers)` picks the transport for a forge call and runs its handler. Nothing falls back to another transport.
- `Vf.Forge.Api.request/3`: `request(method, url, opts)` makes one HTTP request and returns the status and the body. The token is sent only as a bearer header.
- `Vf.Forge.Wrapper`: `remote_url/1`, `repo/1`, `flavour/1`, `capabilities/1` (all false) and `notes_fetch_refspec/1`, the git-level calls.
- `Vf.Forge.Registry`: `with_defaults/0`, `put_hint/2`, `register/2`, `open/4` and `lookup/2`. A flavour with no adapter is `{:error, {:unsupported, _}}`.
- `Vf.Forge.GitHub`: the GitHub adapter, on the api transport.
- `use Vf.Forge.Stub, flavour: f`: defines a stub adapter. `Vf.Forge.Gitea`, `Vf.Forge.Forgejo` and `Vf.Forge.GitLab` use it.

## Depends on

- `vf_interface`, `vf_git`
- Test only: `vf_testrepo`, `vf_test_mock`

## Used by

- `vf_cli`, `vf_flow`, `vf_release`

## Tests

`cd apps/vf_repo && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/` and `lib/vf/forge/stub.ex`).

## Design

[vf_repo.md](../../design/vf_repo.md) covers the forge access: how a call picks its transport, the api and wrapper transports, the adapter registry, the GitHub adapter, and the stubs.
