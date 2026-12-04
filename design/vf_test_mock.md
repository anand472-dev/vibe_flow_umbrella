# vf_test_mock

Status: built, as test support only. Checked against `apps/vf_test_mock` on 2026-12-04.

## 1. Purpose

`vf_test_mock` holds the test doubles that other apps' tests use. It is test support: nothing in it runs in production, and every app that uses it lists it with `only: :test`. It has two modules. `Vf.TestMock.FakeTransporter` implements the `Vf.Transport` behaviour from `vf_interface`; the term it is built with says how it answers, and it starts no process. `Vf.TestMock.FakeGitHub` is an in-memory GitHub that answers the routes of the GitHub adapter in `vf_repo`, in the shape of `Vf.Forge.Api.request/3`. The app owns the fakes' answers and their state. It does not own the transporter behaviour (`vf_interface`) or the GitHub adapter (`vf_repo`).

## 2. Public interface

| Entry point                               | Kind     | Arguments and result                                                                                                     | Exit code or error                                        |
| ----------------------------------------- | -------- | ------------------------------------------------------------------------------------------------------------------------ | --------------------------------------------------------- |
| `Vf.TestMock.FakeTransporter.new/1`       | function | `(opts)` with `:respond`, `:reject` and `:name`. Returns the transporter term, `%{name, respond, reject}`.               | None                                                      |
| `Vf.TestMock.FakeTransporter.name/1`      | callback | `(transporter)`. Returns the name, `"fake"` by default.                                                                  | None                                                      |
| `Vf.TestMock.FakeTransporter.send/2`      | callback | `(transporter, items)`. Returns `{:ok, [Vf.Transport.Ack]}` for at most 25 items, or `{:error, transport_error}`.        | `{:failed, msg}`, `{:unavailable, ms}` or `:timeout` (§5) |
| `Vf.TestMock.FakeGitHub.start/0`          | function | Starts an unlinked Agent that holds the state. Returns its pid.                                                          | None                                                      |
| `Vf.TestMock.FakeGitHub.stop/1`           | function | `(pid)`. Stops the Agent.                                                                                                | None                                                      |
| `Vf.TestMock.FakeGitHub.install/1`        | function | `(pid)`. Sets `:forge_http` in the `vf_repo` application environment to a three-argument function that calls `handle/4`. | None                                                      |
| `Vf.TestMock.FakeGitHub.uninstall/0`      | function | Deletes `:forge_http` from the `vf_repo` application environment.                                                        | None                                                      |
| `Vf.TestMock.FakeGitHub.put_release/2`    | function | `(pid, tag)`. Adds a release for the tag. Returns its id.                                                                | None                                                      |
| `Vf.TestMock.FakeGitHub.put_pull/3`, `/4` | function | `(pid, head, base, state \\ "open")`. Adds a pull request. Returns its number.                                           | None                                                      |
| `Vf.TestMock.FakeGitHub.put_review/4`     | function | `(pid, number, login, review_state)`. Adds a review to the pull request. Returns `:ok`.                                  | None                                                      |
| `Vf.TestMock.FakeGitHub.pull_state/2`     | function | `(pid, number)`. Returns the pull request's state, or `nil`.                                                             | None                                                      |
| `Vf.TestMock.FakeGitHub.requests/1`       | function | `(pid)`. Returns the answered requests as `{method, url}`, in order.                                                     | None                                                      |
| `Vf.TestMock.FakeGitHub.assets/2`         | function | `(pid, tag)`. Returns the sorted asset names of the tag's release, or `[]`.                                              | None                                                      |
| `Vf.TestMock.FakeGitHub.asset/3`          | function | `(pid, tag, name)`. Returns the asset's bytes, or `nil`.                                                                 | None                                                      |
| `Vf.TestMock.FakeGitHub.handle/4`         | function | `(pid, method, url, opts)`. Records the request and answers it with `{:ok, status, body}`.                               | Statuses 404 and 422 (§5)                                 |

The app adds no command to `vf`.

Modules that tests import:

- `Vf.TestMock.FakeGitHub`, aliased as `Fake` or `FakeGitHub` in five test files: `apps/vf/test/vf/main_forge_test.exs:14`, `apps/vf_flow/test/vf/flow/integrate_test.exs:11`, `apps/vf_flow/test/vf/flow/integrate_local_test.exs:10`, `apps/vf_release/test/vf/release/publish_test.exs:10` and `apps/vf_repo/test/vf/forge/github_conformance_test.exs:5`.
- `Vf.TestMock.FakeTransporter` is imported by no test outside this app. Its own test is `test/vf/test_mock/fake_transporter_test.exs`.

## 3. Behaviour

| Rule | Statement                                                                                                                                                                                                                | Enforced in                                                              | Tested in                                                                                                                                                                                   |
| ---- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| R1   | `FakeTransporter.new/1` defaults the name to `"fake"`, the answer to `:accept` and the reject list to `[]`.                                                                                                              | `lib/vf/test_mock/fake_transporter.ex` `new/1`                           | `test/vf/test_mock/fake_transporter_test.exs` "the name is the one given, and \"fake\" by default"; "by default every item is accepted, in order"                                           |
| R2   | `send/2` refuses a batch of more than 25 items with `{:error, {:failed, msg}}`, and answers no item.                                                                                                                     | `lib/vf/test_mock/fake_transporter.ex` `send/2`, first clause            | `test/vf/test_mock/fake_transporter_test.exs` "a batch of 25 is accepted and a batch of 26 is refused (T-I3)"                                                                               |
| R3   | `:accept` answers every item `accepted`, in the batch's order.                                                                                                                                                           | `lib/vf/test_mock/fake_transporter.ex` `answer/2` for `:accept`          | `test/vf/test_mock/fake_transporter_test.exs` "by default every item is accepted, in order"                                                                                                 |
| R4   | `{:retry, ms}` answers every item `retry`, with the reason `retry after N ms`, where `N` is `ms`.                                                                                                                        | `lib/vf/test_mock/fake_transporter.ex` `answer/2` for `{:retry, _}`      | `test/vf/test_mock/fake_transporter_test.exs` "a retry answer keeps every item pending, with its backoff in the reason"                                                                     |
| R5   | For `:accept` and `{:retry, _}`, an id in `:reject` is answered `rejected` with reason "rejected by the fake", and the other items get the normal answer.                                                                | `lib/vf/test_mock/fake_transporter.ex` `ack/3`                           | `test/vf/test_mock/fake_transporter_test.exs` "listed ids are rejected, and the others get the normal answer"                                                                               |
| R6   | `{:unavailable, ms}` refuses the whole batch with `{:error, {:unavailable, ms}}`.                                                                                                                                        | `lib/vf/test_mock/fake_transporter.ex` `send/2`                          | `test/vf/test_mock/fake_transporter_test.exs` "an unavailable transporter refuses the whole batch with its retry delay"                                                                     |
| R7   | `:timeout` fails the whole batch with `{:error, :timeout}`.                                                                                                                                                              | `lib/vf/test_mock/fake_transporter.ex` `send/2`                          | `test/vf/test_mock/fake_transporter_test.exs` "a timeout fails the whole batch"                                                                                                             |
| R8   | `FakeGitHub.start/0` starts an unlinked Agent with empty releases, assets, pulls, reviews and requests.                                                                                                                  | `lib/vf/test_mock/fake_github.ex` `start/0`                              | `test/vf/test_mock/fake_github_test.exs`, through its `setup` block (every test)                                                                                                            |
| R9   | `handle/4` records `{METHOD, url}` before it routes the request. `requests/1` returns the records in order.                                                                                                              | `lib/vf/test_mock/fake_github.ex` `handle/4`, `requests/1`               | `test/vf/test_mock/fake_github_test.exs` "an unknown path or method is 404, and every call is recorded in order"                                                                            |
| R10  | A path that does not start with `repos/<owner>/<name>` answers `{:ok, 404, "Not Found"}`, and so does a method and path that no route covers.                                                                            | `lib/vf/test_mock/fake_github.ex` `route/5`, `repo_route/5` fallback     | `test/vf/test_mock/fake_github_test.exs` "an unknown path or method is 404, and every call is recorded in order"                                                                            |
| R11  | `GET releases/tags/<tag>` answers 200 with `{id, tag_name}` when the tag has a release. The tag is percent-decoded first. Otherwise it answers 404.                                                                      | `lib/vf/test_mock/fake_github.ex` `repo_route/5` for `GET releases/tags` | `test/vf/test_mock/fake_github_test.exs` "a tag that has a release is found, and one that has none is 404"; "a percent-encoded tag is decoded before it is looked up"                       |
| R12  | `POST releases` answers 201 with a new id, or 422 when the tag already has a release.                                                                                                                                    | `lib/vf/test_mock/fake_github.ex` `repo_route/5` for `POST releases`     | `test/vf/test_mock/fake_github_test.exs` "POST creates a release, and a second release of the tag is 422"                                                                                   |
| R13  | `POST releases/<id>/assets?name=<name>` stores the bytes under the name and answers 201. It answers 404 when no release has that id, and 422 `already_exists` when the release already has an asset of that name.        | `lib/vf/test_mock/fake_github.ex` `repo_route/5` for `POST .../assets`   | `test/vf/test_mock/fake_github_test.exs` "an upload is stored under its name, and a same-name upload is 422"; "an upload to a release that is not there is 404"                             |
| R14  | `GET releases/<id>/assets` lists the assets of that release as `{id, name}`, and no other release's.                                                                                                                     | `lib/vf/test_mock/fake_github.ex` `repo_route/5` for `GET .../assets`    | `test/vf/test_mock/fake_github_test.exs` "the list is the release's own assets, and DELETE removes one of them"                                                                             |
| R15  | `DELETE releases/assets/<id>` answers 204 and removes the asset. It answers 404 when no asset has that id.                                                                                                               | `lib/vf/test_mock/fake_github.ex` `repo_route/5` for `DELETE`            | `test/vf/test_mock/fake_github_test.exs` "the list is the release's own assets, and DELETE removes one of them"                                                                             |
| R16  | `GET pulls` lists the open pull requests whose head is the part of the `head` query after its first `:` (the whole value when there is no `:`), and whose base is the `base` query. The owner before the `:` is ignored. | `lib/vf/test_mock/fake_github.ex` `repo_route/5` for `GET pulls`         | `test/vf/test_mock/fake_github_test.exs` "the open requests for a head that carries the owner, and a base, are listed"                                                                      |
| R17  | `POST pulls` opens a pull request in state `open` and answers 201. It answers 422 when an open pull request already has the same head and base.                                                                          | `lib/vf/test_mock/fake_github.ex` `repo_route/5` for `POST pulls`        | `test/vf/test_mock/fake_github_test.exs` "POST opens a request, and a second open one for the same branches is 422"                                                                         |
| R18  | `GET pulls/<n>` answers 200 with the pull request, or 404. `GET pulls/<n>/reviews` lists the reviews in the order they were added, and `[]` when there are none.                                                         | `lib/vf/test_mock/fake_github.ex` `repo_route/5` for `GET pulls/...`     | `test/vf/test_mock/fake_github_test.exs` "GET returns a request by its number, and 404 for a number that is not there"; "the reviews of a request are listed, in the order they were added" |
| R19  | `install/1` makes `handle/4` the `:forge_http` of `vf_repo`. `uninstall/0` removes it.                                                                                                                                   | `lib/vf/test_mock/fake_github.ex` `install/1`, `uninstall/0`             | `test/vf/test_mock/fake_github_test.exs` "install sets the HTTP layer of vf_repo, and uninstall removes it"                                                                                 |

## 4. State and files

No file is read or written. The state is in memory.

| Location                                                | Kind                                                            | Written by                                                             | When                                                                   |
| ------------------------------------------------------- | --------------------------------------------------------------- | ---------------------------------------------------------------------- | ---------------------------------------------------------------------- |
| The Agent from `FakeGitHub.start/0`                     | in memory: releases, assets, pulls, reviews and the request log | `FakeGitHub` functions, and `handle/4` for every request               | from `start/0` until `stop/1`; one Agent for each test that starts one |
| Numbers of releases, assets and pulls                   | one counter in the Agent (`allocate/1`), shared by all three    | `put_release/2`, `put_pull/4`, and the POST routes that create an item | while the Agent lives                                                  |
| `:forge_http` in the `:vf_repo` application environment | VM-wide application environment, a three-argument function      | `FakeGitHub.install/1`, deleted by `uninstall/0`                       | while installed, for the whole VM                                      |
| The transporter term                                    | a plain map                                                     | `FakeTransporter.new/1`                                                | no process, no state                                                   |

## 5. Errors

The fakes do not raise. They answer with the shapes the code under test expects.

| Shape                                         | When                                                       | Text the user sees                                                                        |
| --------------------------------------------- | ---------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| `{:error, {:failed, msg}}`                    | R2: `FakeTransporter.send/2` on more than 25 items         | None. Test-only.                                                                          |
| `{:error, {:unavailable, retry_after}}`       | R6                                                         | None. Test-only.                                                                          |
| `{:error, :timeout}`                          | R7                                                         | None. Test-only.                                                                          |
| `{:ok, 404, "Not Found"}`                     | R10, R11, R15, and a missing pull request or release       | The GitHub adapter in `vf_repo` receives the status. The text it shows is that adapter's. |
| `{:ok, 422, "Validation Failed"}`             | R12: a second release of a tag                             | As above.                                                                                 |
| `{:ok, 422, "already_exists"}`                | R13: a second asset of a name in one release               | As above.                                                                                 |
| `{:ok, 422, "A pull request already exists"}` | R17: a second open pull request for the same head and base | As above.                                                                                 |

`FakeGitHub.handle/4` never returns `{:error, failure}`, although the `vf_repo` adapter handles that shape too.

## 6. Dependencies

- **Depends on:** `vf_interface`, for the `Vf.Transport` behaviour and `Vf.Transport.Ack` (`apps/vf_test_mock/lib/vf/test_mock/fake_transporter.ex:18, 20`). `FakeGitHub` uses no umbrella module.
- **Used by (test only):** `vf` (`apps/vf/test/vf/main_forge_test.exs`), `vf_flow` (`test/vf/flow/integrate_test.exs`, `integrate_local_test.exs`), `vf_release` (`test/vf/release/publish_test.exs`) and `vf_repo` (`test/vf/forge/github_conformance_test.exs`). Each lists `vf_test_mock` with `only: :test` in its `mix.exs`.

Checked against every `apps/*/mix.exs`. No app lists `vf_test_mock` without `only: :test`.

## 7. Decisions

- ADR-E02: no runtime dependency beyond `vf_interface`. The fakes use the standard library only (`Agent`, `JSON`, `URI`).
- ADR-E17, the note of 2026-12-02: release, asset, review and merge calls go through the forge's own API, not the vendored git wrapper. `FakeGitHub` answers those calls.

## 8. Tests

- Run: `cd apps/vf_test_mock && MIX_ENV=test mix coveralls` (the gate is 100%). The app has no `test/support/` directory, so `coveralls.json` skips nothing.
- `test/test_helper.exs`: `ExUnit.start()` only.
- `test/vf/test_mock/fake_transporter_test.exs` (async): the behaviour, the name, the defaults, each answer and the 25-item limit.
- `test/vf/test_mock/fake_github_test.exs` (not async, because `install/1` sets a VM-wide application environment): releases, assets, pull requests, routing, and `install/1` with `uninstall/0`.
- No fixtures.
- Not covered: how the consumers use the fakes. Those are tested in the consumer apps listed in §6. No test calls `FakeTransporter` through `vf_delivery`, because `vf_delivery` does not use it. The fake answers the auth probe, `GET /user`, with 404 (the routing test asserts it), so the probe's success path is not tested here.

## 9. Not built and known gaps

- `FakeTransporter` has no caller outside its own test. The transporter sink in `vf_delivery` writes a file and does not call a transporter behaviour (`apps/vf_delivery/lib/vf/delivery/transporter_file.ex`).
- The GitHub adapter calls `GET /user` for its auth probe (`apps/vf_repo/lib/vf/forge/github.ex:85`). The fake does not model that route and answers 404. Every other route that the adapter calls (`github.ex` lines 133, 159, 176, 219, 235, 259, 268-270, 285, 310) is modelled.
- The fake ignores `per_page` and the `state` query on `GET pulls`, and it returns all pages in one reply.
- `ADR-E11`, amended on 2026-11-30, says the forge API transports are deferred and "their tests do not run in milestone 1". The tests that use `FakeGitHub` run in this build: `apps/vf_repo/test/vf/forge/github_conformance_test.exs`, `apps/vf_flow/test/vf/flow/integrate_test.exs`, `apps/vf_release/test/vf/release/publish_test.exs` and `apps/vf/test/vf/main_forge_test.exs`. The decision and the tests disagree, and the owner has not said which one stands.
