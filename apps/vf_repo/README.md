# vf_repo

`vf_repo` holds the forge access of `vf`. `Vf.Forge.Access.divert/4` sends each forge call to one transport: the git-level wrapper (over `vf_git`), the api transport (one HTTP request made with OTP's `:httpc`), or the cli transport, which is a stub. The app also holds the adapter registry, the GitHub adapter and three forge adapter stubs. Status: built for the diverting function, the api and wrapper transports, the registry and the GitHub adapter, which is built on the api transport. The Gitea, Forgejo and GitLab adapters and the cli transport are stubs: every callback that can fail returns `{:error, {:not_available, _}}`.

## Public entry points

- `Vf.Forge.Access.divert/4`: `divert(command, transport_for, operation, handlers)` picks the transport for a forge call and runs its handler. Nothing falls back to another transport.
- `Vf.Forge.Api.request/3`: `request(method, url, opts)` makes one HTTP request and returns the status and body. The token is sent only as a bearer header.
- `Vf.Forge.Wrapper`: `remote_url/1`, `repo/1`, `flavour/1`, `capabilities/1` (all false) and `notes_fetch_refspec/1`, the git-level calls.
- `Vf.Forge.Registry`: `with_defaults/0`, `put_hint/2`, `register/2`, `open/4` and `lookup/2`. A flavour with no adapter is `{:error, {:unsupported, _}}`.
- `use Vf.Forge.Stub, flavour: f`: defines a stub adapter. `Vf.Forge.Gitea`, `Vf.Forge.Forgejo` and `Vf.Forge.GitLab` use it. `Vf.Forge.GitHub` is not a stub: it is built on the api transport.

## Depends on

`vf_interface`, `vf_git`.

## Used by

`vf_cli`: the forge check of `vf doctor` calls `Vf.Forge.Wrapper.remote_url/1` and uses `Vf.Forge.Registry`.

## Tests

Run `mix test` in `apps/vf_repo`. Coverage threshold: `minimum_coverage` 100 in `coveralls.json`. That file skips `test/support/` and `lib/vf/forge/stub.ex`.

## Design

[design/vf_repo.md](../../design/vf_repo.md). Sections 2 to 4 cover the forge access, and section 8 covers the registry and the stubs.
