# vf_test_mock

`vf_test_mock` holds the test-only doubles for the other apps, and nothing in it runs in production. Its one module, `Vf.TestMock.FakeTransporter`, implements the `Vf.Transport` behaviour from `vf_interface`. The term it builds says how it answers: accept, retry, unavailable or timeout, with per-item rejects. It starts no process. Status: test-only.

## Public entry points

- `Vf.TestMock.FakeTransporter.new/1`: builds the transporter term. The options are `:respond`, `:reject` and `:name`.
- `Vf.TestMock.FakeTransporter.send/2`: the `Vf.Transport` callback. It refuses a batch of more than 25 items.
- `Vf.TestMock.FakeTransporter.name/1`: returns the name given to `new/1`, `"fake"` by default.

## Depends on

`vf_interface`. This is a regular dependency in `mix.exs`, not a test-only one.

## Used by

None. No umbrella `mix.exs` lists this app yet.

## Tests

Run `mix test` in `apps/vf_test_mock`. Coverage threshold: `minimum_coverage` 100 in `coveralls.json`.

## Design

No `design/vf_test_mock.md` exists. Nearest design document: [design/ARCHITECTURE.md](../../design/ARCHITECTURE.md), §2, in the changes adopted on 2026-12-03, which add this app.
