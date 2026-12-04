# vf_test_mock

Test-only doubles for the other apps. Nothing in it runs in production. `Vf.TestMock.FakeTransporter` implements the `Vf.Transport` behaviour from `vf_interface`: the term it builds says how it answers (accept, retry, unavailable or timeout), with per-item rejects. `Vf.TestMock.FakeGitHub` is an in-memory GitHub for the route tests of `vf integrate` and `vf publish`. The app starts no process unless a test calls `FakeGitHub.start`. Version 0.1.0. Status: test only.

## Public entry points

- `Vf.TestMock.FakeTransporter.new/1`: builds the transporter term. Its options are `:respond`, `:reject` and `:name`.
- `Vf.TestMock.FakeTransporter.send/2`: the `Vf.Transport` callback. It refuses a batch of more than 25 items.
- `Vf.TestMock.FakeTransporter.name/1`: the name given to `new/1`, `"fake"` by default.
- `Vf.TestMock.FakeGitHub`: `start` returns an Agent that holds the state, and `stop` ends it. `install` sets the fake as the HTTP layer of `vf_repo` (its `:forge_http` setting), and `uninstall` removes it. A test seeds releases, pull requests and reviews with `put_release`, `put_pull` and `put_review`, and reads back what the code did with `requests`, `assets`, `asset` and `pull_state`.

## Depends on

- `vf_interface` (a regular dependency in `mix.exs`)

## Used by

- Test only: `vf`, `vf_flow`, `vf_release`, `vf_repo`

## Tests

`cd apps/vf_test_mock && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[vf_test_mock.md](../../design/vf_test_mock.md) covers the two fakes: the answers that `FakeTransporter` gives, and the GitHub routes and state that `FakeGitHub` answers and keeps.
