# vf_repo: design

Status: design, 2026-12-02. Covers the forge access only: how a forge call is diverted to a transport, and the api and wrapper transports. The registry and the stubs are in §8. The GitHub adapter and the adapter rules are in the C16 sections at the end. The cli transport is not built.

## 1. Scope and dependencies

- vf_repo holds the forge access. It builds three things in this build: the diverting function (`Vf.Forge.Access.divert/4`), the api transport (`Vf.Forge.Api`), and the wrapper transport (`Vf.Forge.Wrapper`).
- The cli transport stays a stub. It returns `{:error, {:not_available, _}}`, as ADR-E11 requires.
- vf_repo depends on `vf_interface` (the behaviour, its types, `parse_remote/1` and `detect/2`) and on `vf_git` (the vendored git wrapper, through `Vf.Git.Wrapper`, and `Vf.Exec`).
- vf_repo does not depend on `vf_config` (vf_config §3, D8). The caller passes in the resolved transport, so the precedence rules stay in one place.
- This design amends vf_interface D-stubs and ADR-E11 for the api and wrapper transports only (§6).

## 2. The diverting function

```elixir
@spec divert(command :: String.t(), transport_for :: (String.t() -> transport()),
             operation :: atom(), handlers :: %{optional(transport()) => (-> term())}) :: term()
```

- `transport_for` maps a command name to a transport. The caller passes `&Vf.Config.forge_transport(policy, &1)`. That function applies `forge.transport.<command>`, then `forge.transport`, then `cli` (vf_config §12.1, P-43). divert does not read configuration.
- `handlers` holds one zero-argument function per transport. Each adapter supplies the handlers it implements.

The rules, in order:

1. The transport is `:wrapper` and the operation is git-level (`notes_fetch_refspec`, `flavour`, `repo`, `capabilities`). The wrapper handler runs.
2. The transport is `:wrapper` and the operation is anything else. The result is `{:error, {:not_available, _}}`. The message names `forge.transport.<command>` and says to set it to `api` or `cli` for this command. There is no fallback (vf_interface §5.5, R2).
3. The transport is `:api`. The api handler runs. If the adapter has no api handler, the result is `{:error, {:not_available, _}}`.
4. The transport is `:cli`. The result is `{:error, {:not_available, "the cli transport is not built in this build"}}`.

## 3. The api transport

- A request is made with `:httpc` from OTP. Its arguments are the method, the full URL, the token, and the name of the token variable.
- The token is an argument of `Vf.Forge.Api.request/3`. The api transport never reads the policy or the environment; the adapters take the token as an argument (see the C16 spec: vf_forge). The token goes in an `authorization: Bearer` header and nowhere else: not in argv, not in the URL, not in a log, and not in an error (F-I3, AD-9).
- A missing or empty token is `{:error, {:auth, "no forge token: set <token_env>"}}`. Nothing is sent.
- Timeout: 20 seconds by default (vf_interface §5.8).
- Redirects are not followed. A 3xx answer is `{:error, {:transport, _}}`.
- TLS: an `https` URL verifies the server certificate against the OTP certificate store, and checks the host name. An `http` URL is sent without TLS. It is used for an explicitly given `http://` base URL, such as a self-hosted forge on a private network, and for tests.
- Retries: a 5xx answer is retried once, and only for `GET`, `HEAD`, `PUT` and `DELETE`. `POST` and `PATCH` are never retried (vf_interface §5.8).
- Results:
  - a 2xx, or a 4xx other than 401 and 403, is `{:ok, status, body}`. The adapter maps the status, for example a 404 that means "no release";
  - 401 and 403 are `{:error, {:auth, "the forge refused the token"}}`;
  - a 5xx that is still there after the retry is `{:error, {:transport, "the forge answered <status>"}}`;
  - a timeout is `{:error, {:transport, "the request timed out"}}`;
  - a connection that cannot be made is `{:error, {:transport, "the request could not be made"}}`.
- Error messages are fixed text and a status code. The response body is never put in an error.

## 4. The wrapper transport

The state of a wrapper call is `%{path: path, remote: remote, hint: hint}`, where `path` is the repository, `remote` is the remote name (`"origin"` by default), and `hint` is the flavour named by `forge.flavour`, or `nil`. It may also carry `env`, the environment whose `PATH` finds git (DR-I4, 2026-12-03). Without it, git is found on the VM's PATH.

- `notes_fetch_refspec/1` returns `"+refs/notes/vibeflow:refs/notes/vibeflow"`.
- `remote_url/1` reads `remote.<remote>.url` through `Vf.Git.Wrapper.config_list/2`. Without that key, the result is `{:error, {:usage, "no remote named <remote> is configured"}}`.
- `repo/1` parses the URL with `Vf.Forge.parse_remote/1`.
- `flavour/1` calls `Vf.Forge.detect/2` with the URL and the hint.
- `capabilities/1` returns all false (decision D-caps-off, §5).

Each function returns a tagged result. The flavour adapter wraps it in its behaviour callback.

## 5. Decisions

| ID                     | Decision                                                                                                                                                                                                                                                                                                                                              |
| ---------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| D-access-divert        | `Vf.Forge.Access.divert/4` is the one place that chooses a transport for a forge call.                                                                                                                                                                                                                                                                |
| D-access-resolution    | The caller passes the resolved transport. The precedence rule is vf_config's `forge_transport/2`, so it is not repeated here.                                                                                                                                                                                                                         |
| D-access-wrapper-scope | The wrapper runs only the four git-level operations. Any other operation through the wrapper is refused, and the message names the command key to change (vf_interface §5.5).                                                                                                                                                                         |
| D-api-token            | The token is an argument, sent as a bearer header. It never appears in argv, a URL, a log or an error.                                                                                                                                                                                                                                                |
| D-api-retry            | One retry, for a 5xx answer, and only for an idempotent method (`GET`, `HEAD`, `PUT`, `DELETE`).                                                                                                                                                                                                                                                      |
| D-api-timeout          | 20 seconds by default. The caller may set another value.                                                                                                                                                                                                                                                                                              |
| D-api-redirect         | Redirects are not followed. A redirect is a transport error.                                                                                                                                                                                                                                                                                          |
| D-api-tls              | An `https` URL verifies the certificate and the host name.                                                                                                                                                                                                                                                                                            |
| D-api-http             | An `http` URL is sent in plain text, and only when the caller gives one. Nothing is changed to `https`.                                                                                                                                                                                                                                               |
| D-api-messages         | Error messages are fixed text and status codes. The response body is never in an error.                                                                                                                                                                                                                                                               |
| D-caps-off             | In this build the stub flavours report all capabilities false. Their release, asset and review endpoints are not built, and a true capability would promise a call that fails. The GitHub adapter reports releases and assets true, because those calls are built, and protected branches false. Unknown hosts are false as well (vf_interface §5.4). |
| D-cli-stub             | The cli transport is a stub that returns `not_available`.                                                                                                                                                                                                                                                                                             |

## 6. Amendments to earlier decisions

- vf_interface D-stubs and ADR-E11 say the forge adapters are stubs in this build. This design builds the api and wrapper transports, because the owner asked for them. The cli transport and the Gitea, Forgejo and GitLab adapters still return `not_available`. The GitHub adapter is built for the api transport (see the C16 spec: vf_github). The owner should confirm this change in ADR-E11.

## 7. Tests

| Case                                                                                   | Scope                                       |
| -------------------------------------------------------------------------------------- | ------------------------------------------- |
| divert: the command key wins over the global value                                     | the diverting function                      |
| divert: the global value is used when no command key is set                            | the diverting function                      |
| divert: the wrapper refuses a non-git operation, and the message names the command key | the diverting function                      |
| divert: the cli transport is `not_available`                                           | the diverting function                      |
| api: a bearer token is sent, and a missing token sends nothing                         | the api transport                           |
| api: 401 and 403 are `auth`, and the token is absent from the error                    | the api transport                           |
| api: a 404 is returned for the adapter to map                                          | the api transport                           |
| api: a redirect is not followed                                                        | the api transport                           |
| api: a 5xx on an idempotent method is retried once                                     | the api transport                           |
| api: a 5xx on `POST` is not retried                                                    | the api transport                           |
| api: a timeout and a refused connection are transport errors                           | the api transport                           |
| api: TLS options verify the peer for `https` only                                      | the api transport                           |
| wrapper: the remote URL, the repo, the flavour and the hint                            | the wrapper transport, on a real repository |
| wrapper: capabilities are all false                                                    | the wrapper transport                       |

## 8. Registry, stubs and conformance (changes adopted, 2026-12-02)

### 8.1 Registry (vf_interface §5.3)

- `Vf.Forge.Registry` is a plain struct with `adapters` (in registration order) and `hint` (the `forge.flavour` policy value, as a flavour atom or `nil`).
- `with_defaults/0` is empty. `register/2` adds an adapter once. `put_hint/2` sets the hint.
- `open/4` parses the remote, detects its flavour with the hint, and calls the adapter for that flavour. A flavour with no adapter, including an unknown host, is `{:error, {:unsupported, _}}` (F-I2, FG-6).
- An adapter's plain contract is `flavour/0` and `open/4`.

### 8.2 Stubs (ADR-E11, IF-6)

- `use Vf.Forge.Stub, flavour: f` defines an adapter in the module that uses it. `Vf.Forge.Gitea`, `Vf.Forge.Forgejo` and `Vf.Forge.GitLab` are the three forge stubs. `Vf.Forge.GitHub` is built, for the api transport (see the C16 spec: vf_github).
- Every callback that can return an error returns `{:error, {:not_available, "the <flavour> adapter is not built in this build"}}`. `open/4` refuses in the same way, so a stub never makes a handle.
- Callbacks with no error in their type return values that are true for any build: `flavour/1` the flavour, `notes_fetch_refspec/1` the refspec, `capabilities/1` all false.
- `repo/1` has no error to return, and a stub never makes a handle to read from, so it raises (D-stub-repo).

### 8.3 Conformance (vf_interface §5.10)

The in-memory `Vf.Forge.Fake` (test support) implements the whole behaviour and honours its capabilities. The conformance cases run against it.

| Case              | Status                                                                                                                                                   |
| ----------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| FG-5              | done: a handle shows no token, and its state cannot be JSON-encoded                                                                                      |
| FG-6              | done: the registry refuses a flavour with no adapter as `unsupported`                                                                                    |
| FG-7              | done: `release_exists` after `create_release` is true                                                                                                    |
| FG-8              | done: a second upload of the same asset name replaces the first, and both return `{:ok, :ok}` (D-upload-replace)                                         |
| FG-9              | done for the fake: a false capability returns `unsupported` (D-caps-unsupported). Not run against the stubs, because a stub refuses with `not_available` |
| FG-10             | done: a review request is `:open`, then `:approved`, and the fake never merges                                                                           |
| FG-4 capabilities | partly: an unknown host is `unsupported` at the registry. There is no adapter to check the capabilities of                                               |
| AD-1 to AD-11     | not done: they need an adapter that calls a forge                                                                                                        |
| IF-6              | done for the three forge stubs. The commit-agent and transporter stubs are not built                                                                     |

### 8.4 Decisions

| ID                  | Decision                                                                                            |
| ------------------- | --------------------------------------------------------------------------------------------------- |
| D-stub-repo         | `repo/1` raises on a stub, because it has no error to return and no handle.                         |
| D-upload-replace    | A second upload of the same asset name replaces the first.                                          |
| D-caps-unsupported  | A call that needs a false capability returns `{:error, {:unsupported, _}}`, before any other check. |
| D-release-duplicate | A second `create_release` for a tag is `{:error, {:usage, _}}`, and the first release is kept.      |
| D-release-missing   | `release_by_tag` for a tag with no release is `{:error, {:usage, _}}`.                              |
| D-registry-dedupe   | Registering the same adapter twice changes nothing.                                                 |

## C16 spec: vf_forge

The forge callbacks are in vf_interface §5, which is newer than this section. This section keeps the adapter, registry and conformance rules.

### Status and decisions

Built in wave 2. The registry, the stubs and the api transport (`Vf.Forge.Api`, `:httpc`, server certificate verified, no redirects) are in `vf_repo`. The behaviour `Vf.Forge` and its types are in `vf_interface` (§1). The cli transport is not built in this build (§1, §2). Gitea, Forgejo and GitLab are stubs (ADR-E11). GitHub is built for the api transport; see the vf_github section below. The registry's `with_defaults/0` is empty, so `vf_cli` registers each adapter. Recorded decisions: `release_ref` is `%{id, tag}` (D-release-ref), and the fake's capabilities default on.

Decisions of the implementing agent (2026-12-01), approved by the owner on 2026-12-01:

- The policy is read. `detect/2` takes the `forge.flavour` policy value as its hint, so the policy wins over the known hosts. `forge.token_env` (default `VF_FORGE_TOKEN`) names the token variable. `forge.transport` decides whether `vf doctor` checks the forge CLI. The policy keys are the ones vf_config defines.
- `vf doctor --probe` always uses the API transport, whatever `forge.transport` says. The probe is one `GET` of the auth endpoint, and the CLI adds nothing to it.
- Retries: a 5xx reply is retried once, and only for an idempotent method (`GET`, `HEAD`, `PUT`, `DELETE`). A `POST` is never retried (NFR-C16-1). A create that the forge completed before it answered 5xx would be sent again and duplicate the release.
- The live test reads its token from the variable that the repository's policy names (`forge.token_env`). Nothing in `vf_repo`'s product code reads the policy: the adapters take the token as an argument.

### Adapter and registry rules

- Each adapter module exports `flavour/0` and `open(forge_repo, transport, token, options)`. This is a plain module contract, not a behaviour. The token is the value the caller read, or `nil`. `options` takes `:token_env`, the name of the variable.
- The adapter takes the token as an argument and reads no environment. The token is a plain value, not a wrapper type. It is never stored in an event, log, message, `inspect` output or serialised form (C16 I3).
- Each adapter is meant to implement both transports, `cli` and `api`. In this build only the GitHub adapter implements a transport, and it implements the api transport.
- CLI transport rule: the CLI child is started through `Vf.Exec` (ADR-E02). The token reaches that one child process through its CLI variable (`GH_TOKEN`, `GITLAB_TOKEN` or `TEA_TOKEN`), and never on argv. `Vf.Exec` starts children as `sh` through a port, with each inherited name set to `false` in its `:env` option, so the child starts with a cleared environment.
- `Vf.Forge.Registry.with_defaults/0` is empty. `vf_cli` registers each adapter with `Vf.Forge.Registry.register/2`.
- `notes_fetch_refspec` is the same for every flavour (git-level).

### Shared adapter tests

Each adapter runs the conformance tests (a shared ExUnit module) on both transports. The api tests use a local mock HTTP server. The CLI tests use a scripted runner with recorded output, once the CLI transport is built. No test contacts a real forge. Live checks are manual, once per adapter change, with a real token.

| ID    | Case                                                        | Assertion                                                          |
| ----- | ----------------------------------------------------------- | ------------------------------------------------------------------ |
| AD-1  | request path and method for `create_release`                | matches the flavour's endpoint table                               |
| AD-2  | response parsing of a release                               | `ReleaseRef` populated                                             |
| AD-3  | 401 response                                                | `{:error, {:auth, message}}`; token not in the message             |
| AD-4  | 404 on `release_exists`                                     | `{:ok, false}`                                                     |
| AD-5  | upload with a non-ASCII name                                | API: percent-encoded; CLI: usage error, exit 2                     |
| AD-6  | conformance                                                 | FG-7..FG-9                                                         |
| AD-7  | the adapters are not in `Vf.Forge.Registry.with_defaults/0` | absent until `vf_cli` registers them                               |
| AD-8  | both transports, `release_exists`                           | same result                                                        |
| AD-9  | API transport, token in env                                 | bearer header sent; token absent from logs and errors              |
| AD-10 | CLI transport                                               | token in the child's env var, never in argv (scripted runner fake) |
| AD-11 | `forge.transport = api` with no token source                | doctor FAIL naming `VF_FORGE_TOKEN`                                |

### Tests

| ID   | Kind                               | Case                                                               | Assertion                                                                              |
| ---- | ---------------------------------- | ------------------------------------------------------------------ | -------------------------------------------------------------------------------------- |
| FG-1 | ExUnit                             | `parse_remote` for scp-like, https, https with port, ssh with port | owner, name, host correct; `port` is an integer for https with a port, `nil` otherwise |
| FG-2 | ExUnit                             | `detect` known hosts                                               | GitHub, GitLab, Forgejo (codeberg)                                                     |
| FG-3 | ExUnit                             | `detect` with policy override                                      | override wins                                                                          |
| FG-4 | ExUnit                             | unknown host, no override                                          | `{:unknown, host}`, capabilities all false                                             |
| FG-5 | ExUnit                             | `inspect` and JSON encoding of a handle that holds a token         | no value leaked (C16 I3)                                                               |
| FG-6 | ExUnit                             | `Vf.Forge.Registry.open/4` with no adapter for the flavour         | `{:error, {:unsupported, message}}` (C16 I2)                                           |
| FG-7 | conformance (shared ExUnit module) | `release_exists` after `create_release`                            | `{:ok, true}`, every adapter and the fake                                              |
| FG-8 | conformance (shared ExUnit module) | `upload_asset` re-upload of the same name                          | identical defined behaviour                                                            |
| FG-9 | conformance (shared ExUnit module) | `capabilities` vs actual behaviour                                 | false capabilities return `{:error, {:unsupported, _}}`                                |

FG-10 (review requests) is in vf_interface §5.10.

### Invariants

- C16 I1: `detect` is deterministic and total.
- C16 I2: `{:unsupported, _}` is an error value, never a silent no-op.
- C16 I3: tokens never serialise and never appear in an error message.
- C16 I4: no adapter module calls or depends on another adapter module.
- C16 I5: local-only commands (`commit`, `status`) never call a forge. Only `push`, `publish` and `doctor` may.
- C16 I6: `ForgeRepo.port` comes from the remote URL only. An adapter that builds an HTTP(S) base URL for a self-hosted host uses the port when it is not `nil` (owner ruling, 2026-11-28).
- C16 I7: `{:usage, _}` is a request the forge cannot take as given (for example a non-ASCII asset name on the CLI transport). `vf` maps it to exit 2 (vf_cli).

### Non-functional requirements

- NFR-C16-1: Requests time out at 20 s. A 5xx reply is retried once, but only for an idempotent method: GET, HEAD, PUT and DELETE. A POST is never retried (decision 5 of 2026-12-01, above). A POST that the forge completed before it answered 5xx would otherwise be sent again and create a duplicate.
- NFR-C16-2: `Vf.Forge` (the behaviour and its pure functions) has no HTTP client and no process dependency.

### Acceptance

- [ ] FG-1..FG-9 pass, and the app's coverage threshold is met (`mix test --cover`; vf_config D18, ADR-E09 amendment).
- [ ] Each adapter passes AD-1..AD-11 and FG-7..FG-9 on both transports (see the vf_github section).

### Out of scope

Merge requests, webhooks, forge-side squash (a later version), keychain storage (planned).

### Gaps

- Gaps owned here, stated plainly: the release behaviour of a forge (the forge half of the release gap), the forge part of the publish step, and forge flavour detection.
- No adapter has been checked against a real forge.
- The live check needs a throwaway repository, which the owner has not created yet.
- The endpoints are checked only by recorded output or a local mock server, not against a live host. The CLI transport is not built, so its calls are not checked at all.
- Open: the exit code that `vf` gives an `:unsupported` forge result is not decided. The stubs refuse with `:not_available`, which exits 2 (vf_interface §3, R7).

## C16 spec: vf_github

### Status

Module `Vf.Forge.GitHub` in app `vf_repo`. Kind: adapter. Built in wave 2 for the api transport (`Vf.Forge.Api`, `:httpc`, to `api.github.com` and `uploads.github.com`). GitHub is the first adapter. The CLI transport is not built in this build, so the `gh` column below is not exercised. Protected branches are unsupported, because the callback carries no branch name (vf_interface §5.1 lists them as planned for a later version). `gh` 2.93.0 is installed on the build machine.

Not verified live: the live check against a throwaway repository has not been run, because the owner has not created that repository yet. The live check before merge is still open.

Amendment, 2026-12-04 (owner decision): the endpoint table gains four pull request rows, and the adapter calls all four. `vf integrate` needs them to open the review request (create; when the forge answers 422 because the request already exists, find it by head and base), to read its state (get), and to read its reviews (list reviews). The CLI column is the `gh api` form of each call. The CLI transport is not built, so those calls are not exercised. None of the four is verified against a live host.

Decision 7, 2026-12-01 (an agent's decision, not an owner ruling): the same-name asset lookup (`GET .../releases/{id}/assets`) and delete (`DELETE .../releases/assets/{asset_id}`) are rows of the endpoint table below. Neither is verified against a live host.

### Purpose and dependencies

The GitHub adapter for `Vf.Forge`. In this build it implements the api transport. The design also covers the cli transport, which is not built. Default host `github.com`. Only `github.com` is built: a repository on another host is refused when the handle is opened.

Depends on: `vf_interface` (the `Vf.Forge` behaviour). No runtime Hex package is used (ADR-E02). The API transport uses `Vf.Forge.Api` (`:httpc`). The CLI transport, when built, uses `gh`, started through `Vf.Exec`.

### Endpoints

| Operation              | CLI (`gh`)                                                                | API                                                                                       |
| ---------------------- | ------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| create release         | `gh api -X POST repos/{o}/{r}/releases`                                   | `POST /repos/{o}/{r}/releases`                                                            |
| get by tag             | `gh api repos/{o}/{r}/releases/tags/{tag}`                                | `GET /repos/{o}/{r}/releases/tags/{tag}`                                                  |
| upload asset           | `gh release upload`                                                       | `POST https://uploads.github.com/repos/{o}/{r}/releases/{id}/assets?name=…`               |
| list assets            | not used: `gh release upload --clobber` replaces a same-name asset        | `GET /repos/{o}/{r}/releases/{id}/assets` (not verified live)                             |
| delete asset           | not used (see above)                                                      | `DELETE /repos/{o}/{r}/releases/assets/{asset_id}` (not verified live)                    |
| protected branches     | `gh api repos/{o}/{r}/branches/{b}/protection`                            | `GET /repos/{o}/{r}/branches/{b}/protection` (update is `PUT`)                            |
| auth probe             | `gh api user`                                                             | `GET /user`                                                                               |
| create pull request    | `gh api -X POST repos/{o}/{r}/pulls`                                      | `POST /repos/{o}/{r}/pulls` (not verified live)                                           |
| find open pull request | `gh api 'repos/{o}/{r}/pulls?state=open&head={o}:{source}&base={target}'` | `GET /repos/{o}/{r}/pulls?state=open&head={o}:{source}&base={target}` (not verified live) |
| get pull request       | `gh api repos/{o}/{r}/pulls/{number}`                                     | `GET /repos/{o}/{r}/pulls/{number}` (not verified live)                                   |
| list reviews           | `gh api repos/{o}/{r}/pulls/{number}/reviews`                             | `GET /repos/{o}/{r}/pulls/{number}/reviews` (not verified live)                           |

Verified against GitHub's REST documentation (docs.github.com, 2026-11-27), not against a live host: release create and get-by-tag; asset upload to `uploads.github.com` under `/repos/{owner}/{repo}/releases/{release_id}/assets`; branch protection `GET` and `PUT` on `/repos/{owner}/{repo}/branches/{branch}/protection`.

Not verified against a live host: the asset list and asset delete rows (the API transport's same-name replacement, which lists the release's assets and deletes the one with the name before the upload), and the four pull request rows.

### Token and doctor

- Source: `forge.token_env` (default `VF_FORGE_TOKEN`). The CLI transport, once built, passes it as `GH_TOKEN` to the child only, through the `env` option of `Vf.Exec`.
- Minimum gh version: `cli/0` names it (2.93.0). Doctor checks it when the CLI transport is built.
- Doctor auth probe: `GET /user`.

### Public API

`Vf.Forge.GitHub` exports `flavour/0`, `cli/0` (the `gh` binary and its minimum version), `auth_probe/1` and `open/4` (repository, transport, token, options). `vf_cli` registers it through `Vf.Forge.Registry.register/2`. Apart from the `Vf.Forge` callbacks, nothing else is public. Its capabilities are releases and assets true, and protected branches false (D-caps-off, §5).

```elixir
defmodule Vf.Forge.GitHub do
  @behaviour Vf.Forge

  @spec flavour() :: :github
  def flavour, do: :github

  @spec open(Vf.Forge.ForgeRepo.t(), Vf.Forge.transport(), String.t() | nil, keyword()) ::
          {:ok, Vf.Forge.handle()} | {:error, Vf.Forge.forge_error()}
end
```

### Invariants

- GH I1: both transports return the same `ReleaseRef` for the same forge state (AD-8).
- GH I2: the token reaches the child only through `GH_TOKEN` (CLI) or the `Authorization` header (API), never argv, logs or errors (AD-9, AD-10).
- GH I3: endpoints and paths are the ones in the table above; changing one is a spec change first.

### Tests

| ID          | Kind                               | Case                                       | Assertion                 |
| ----------- | ---------------------------------- | ------------------------------------------ | ------------------------- |
| GH-1        | ExUnit                             | asset upload URL uses `uploads.github.com` | matches the verified path |
| GH-2        | ExUnit                             | `protected_branches` on `PUT` vs `GET`     | update uses `PUT`         |
| AD-1..AD-11 | per the vf_forge section above     | shared adapter list, both transports       | pass                      |
| FG-7..FG-9  | conformance (shared ExUnit module) | via `Vf.Forge`                             | pass                      |

### Non-functional requirements

- NFR-C16-GH-1: requests inherit NFR-C16-1 from `Vf.Forge` (20 s timeout; one retry on 5xx for GET, HEAD, PUT and DELETE, never for POST; decision 5 of 2026-12-01 in the vf_forge section).

### Acceptance

- [ ] GH-1, GH-2, AD-1..AD-11 and FG-7..FG-9 pass on the api transport, and on the CLI transport once it is built; the app's coverage threshold is met (vf_config D18, ADR-E09 amendment).
- [ ] Live check: one create and one asset upload on a throwaway test repository, with a real token, before merge. This is an owner step, and it is still open.

### Out of scope

Merge requests, webhooks, and forge features beyond release and asset publishing (a later version).
