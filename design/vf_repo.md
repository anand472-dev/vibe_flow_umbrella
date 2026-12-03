# vf_repo: design

Status: design, 2026-12-02. Covers the forge access only: how a forge call is diverted to a transport, and the api and wrapper transports. The adapters for the four flavours, the registry and the cli transport are not designed here.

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
- The token is an argument of `Vf.Forge.Api.request/3`. The api transport never reads the policy or the environment (C16 decision 6). The token goes in an `authorization: Bearer` header and nowhere else: not in argv, not in the URL, not in a log, and not in an error (F-I3, AD-9).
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

| ID | Decision |
|---|---|
| D-access-divert | `Vf.Forge.Access.divert/4` is the one place that chooses a transport for a forge call. |
| D-access-resolution | The caller passes the resolved transport. The precedence rule is vf_config's `forge_transport/2`, so it is not repeated here. |
| D-access-wrapper-scope | The wrapper runs only the four git-level operations. Any other operation through the wrapper is refused, and the message names the command key to change (vf_interface §5.5). |
| D-api-token | The token is an argument, sent as a bearer header. It never appears in argv, a URL, a log or an error. |
| D-api-retry | One retry, for a 5xx answer, and only for an idempotent method (`GET`, `HEAD`, `PUT`, `DELETE`). |
| D-api-timeout | 20 seconds by default. The caller may set another value. |
| D-api-redirect | Redirects are not followed. A redirect is a transport error. |
| D-api-tls | An `https` URL verifies the certificate and the host name. |
| D-api-http | An `http` URL is sent in plain text, and only when the caller gives one. Nothing is changed to `https`. |
| D-api-messages | Error messages are fixed text and status codes. The response body is never in an error. |
| D-caps-off | In this build every flavour reports all capabilities false. The release, asset and review endpoints of the flavours are not built, and a true capability would promise a call that fails. Unknown hosts are false as well (vf_interface §5.4). |
| D-cli-stub | The cli transport is a stub that returns `not_available`. |

## 6. Amendments to earlier decisions

- vf_interface D-stubs and ADR-E11 say the forge adapters are stubs in this build. This design builds the api and wrapper transports, because the owner asked for them. The cli transport and the four flavour adapters still return `not_available`. The owner should confirm this change in ADR-E11.

## 7. Tests

| Case | Scope |
|---|---|
| divert: the command key wins over the global value | the diverting function |
| divert: the global value is used when no command key is set | the diverting function |
| divert: the wrapper refuses a non-git operation, and the message names the command key | the diverting function |
| divert: the cli transport is `not_available` | the diverting function |
| api: a bearer token is sent, and a missing token sends nothing | the api transport |
| api: 401 and 403 are `auth`, and the token is absent from the error | the api transport |
| api: a 404 is returned for the adapter to map | the api transport |
| api: a redirect is not followed | the api transport |
| api: a 5xx on an idempotent method is retried once | the api transport |
| api: a 5xx on `POST` is not retried | the api transport |
| api: a timeout and a refused connection are transport errors | the api transport |
| api: TLS options verify the peer for `https` only | the api transport |
| wrapper: the remote URL, the repo, the flavour and the hint | the wrapper transport, on a real repository |
| wrapper: capabilities are all false | the wrapper transport |

## 8. Registry, stubs and conformance (changes adopted, 2026-12-02)

### 8.1 Registry (vf_interface §5.3)

- `Vf.Forge.Registry` is a plain struct with `adapters` (in registration order) and `hint` (the `forge.flavour` policy value, as a flavour atom or `nil`).
- `with_defaults/0` is empty. `register/2` adds an adapter once. `put_hint/2` sets the hint.
- `open/4` parses the remote, detects its flavour with the hint, and calls the adapter for that flavour. A flavour with no adapter, including an unknown host, is `{:error, {:unsupported, _}}` (F-I2, FG-6).
- An adapter's plain contract is `flavour/0` and `open/3`.

### 8.2 Stubs (ADR-E11, IF-6)

- `use Vf.Forge.Stub, flavour: f` defines an adapter in the module that uses it. `Vf.Forge.Gitea`, `Vf.Forge.Forgejo`, `Vf.Forge.GitHub` and `Vf.Forge.GitLab` are the four forge stubs.
- Every callback that can return an error returns `{:error, {:not_available, "the <flavour> adapter is not built in this build"}}`. `open/3` refuses in the same way, so a stub never makes a handle.
- Callbacks with no error in their type return values that are true for any build: `flavour/1` the flavour, `notes_fetch_refspec/1` the refspec, `capabilities/1` all false.
- `repo/1` has no error to return, and a stub never makes a handle to read from, so it raises (D-stub-repo).

### 8.3 Conformance (vf_interface §5.10)

The in-memory `Vf.Forge.Fake` (test support) implements the whole behaviour and honours its capabilities. The conformance cases run against it.

| Case | Status |
|---|---|
| FG-5 | done: a secret source shows its name, and it cannot be JSON-encoded |
| FG-6 | done: the registry refuses a flavour with no adapter as `unsupported` |
| FG-7 | done: `release_exists` after `create_release` is true |
| FG-8 | done: a second upload of the same asset name replaces the first, and both return `{:ok, :ok}` (D-upload-replace) |
| FG-9 | done for the fake: a false capability returns `unsupported` (D-caps-unsupported). Not run against the stubs, because a stub refuses with `not_available` |
| FG-10 | done: a review request is `:open`, then `:approved`, and the fake never merges |
| FG-4 capabilities | partly: an unknown host is `unsupported` at the registry. There is no adapter to check the capabilities of |
| AD-1 to AD-11 | not done: they need an adapter that calls a forge |
| IF-6 | done for the four forge stubs. The commit-agent and transporter stubs are not built |

### 8.4 Decisions

| ID | Decision |
|---|---|
| D-stub-repo | `repo/1` raises on a stub, because it has no error to return and no handle. |
| D-upload-replace | A second upload of the same asset name replaces the first. |
| D-caps-unsupported | A call that needs a false capability returns `{:error, {:unsupported, _}}`, before any other check. |
| D-release-duplicate | A second `create_release` for a tag is `{:error, {:usage, _}}`, and the first release is kept. |
| D-release-missing | `release_by_tag` for a tag with no release is `{:error, {:usage, _}}`. |
| D-registry-dedupe | Registering the same adapter twice changes nothing. |
