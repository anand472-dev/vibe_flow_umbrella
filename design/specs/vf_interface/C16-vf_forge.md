# C16 vf_forge (behaviour)

Migrated from C16-vibe_forge.md (Rust build). Elixir app(s): vf_repo (behaviour `Vf.Forge`, ARCHITECTURE §3).

Elixir app: `vf_repo`. Group: C16. Kind: behaviour. Status: built in wave 2 (`Vf.Forge`): the behaviour, `parse_remote/1`, `detect/2`, `flavour_from_name/1`, the handle dispatch (`{module, state}`), and `Vf.Forge.Registry`. Both transports are built: `:cli` runs the forge CLI through `Vf.Exec`, and `:api` runs through `Vf.Forge.Api` (`:httpc`, the server certificate verified, no redirects). The API transport is no longer deferred (ADR-E11 applies to Gitea and GitLab only). Not verified live: the live tests (`apps/vf_repo/test/vf/forge/live_test.exs`) need throwaway repositories the owner has not created yet (Q11), so no adapter has been checked against a real forge. The `Vf.Forge.Registry.with_defaults/0` list is empty, so `vf_cli` registers each adapter. Decisions recorded: `ReleaseRef` is `%{id, tag}` (Q8), and the fake's capabilities default on (Q10).

Decisions of the implementing agent (2026-12-01), approved by the owner on 2026-12-01:

- Decision 2, the policy is read. `detect/2` takes the `forge.flavour` policy value, named by `flavour_from_name/1`, as its hint, so the policy wins over the known hosts. `forge.token_env` (default `VF_FORGE_TOKEN`) names the token variable, and `forge.transport` decides whether the forge CLI is checked (`vf doctor`, C14). The policy keys are C03 Decision 1.
- Decision 3, `vf doctor --probe` always uses the API transport, whatever `forge.transport` says (C14). The probe is one `GET` of the auth endpoint, and the CLI adds nothing to it.
- Decision 5, retries. A 5xx reply is retried once only for an idempotent method (GET, HEAD, PUT, DELETE). A POST is never retried (NFR-C16-1). The reason: a create that the forge completed before it answered 5xx would be sent again and duplicate the release.
- Decision 6, the live test reads its token from the variable the repository's policy names (`forge.token_env`), through `Vf.Config.load/3`. `vf_repo` takes `vf_config` as a test-only dependency for that. The arrow is the one ARCHITECTURE §1 draws. Nothing in `vf_repo`'s product code reads the policy: the adapters take the token as an argument.

## Purpose

The forge behaviour, remote parsing, flavour detection, and the registry. No HTTP and no process. Each forge flavour is a separate adapter module (`Vf.Forge.Gitea`, `Vf.Forge.Forgejo`, `Vf.Forge.GitHub`, `Vf.Forge.GitLab`), selected by `detect`. The behaviour fixes the transport choice (CLI or API), the token rules, and the capability checks every adapter must honour.

## Gaps owned

R1-forge-release (behaviour half), S5-publish (forge part), F-FORGE-DETECT.

## Depends on (umbrella apps)

`vf_git` (remote URL types). Used by: the four adapter modules, `Vf.Forge.Fake` (planned), `vf_cli` (doctor), and the release and composite specs (C13 and C12, which ARCHITECTURE §2 does not assign).

## Public API (frozen)

```elixir
defmodule Vf.Forge do
  @type flavour :: :gitea | :forgejo | :github | :gitlab | {:unknown, host :: String.t()}
  @type transport :: :cli | :api                # policy: forge.transport, default :cli
  @type secret_source :: {:env_var, name :: String.t()} | {:keychain, name :: String.t()}   # holds the source, never the value
  @type forge_error :: {:auth | :unsupported | :usage | :transport | :not_available, message :: String.t()}
  @type release_ref :: map()                    # ReleaseRef: its fields are not given in the Rust spec (Review findings)
  @type handle :: {adapter :: module(), state :: term()}   # the adapter module and its state

  @callback flavour(state :: term()) :: flavour()
  @callback repo(state :: term()) :: Vf.Forge.ForgeRepo.t()        # owner, name, host, port
  @callback release_exists(state :: term(), tag :: String.t()) :: {:ok, boolean()} | {:error, forge_error()}
  @callback create_release(state :: term(), tag :: String.t(), notes :: String.t()) :: {:ok, release_ref()} | {:error, forge_error()}
  @callback upload_asset(state :: term(), release :: release_ref(), name :: String.t(), bytes :: Enumerable.t()) :: {:ok, :ok} | {:error, forge_error()}
  @callback protected_branches(state :: term()) :: {:ok, [String.t()]} | {:error, forge_error()}   # optional; V2 later
  @callback notes_fetch_refspec(state :: term()) :: String.t()     # "+refs/notes/vibeflow:refs/notes/vibeflow"
  @callback capabilities(state :: term()) :: Vf.Forge.Capabilities.t()

  @spec detect(remote_url :: String.t(), hint :: flavour() | nil) :: {:ok, flavour()} | {:error, forge_error()}
  @spec parse_remote(url :: String.t()) :: {:ok, Vf.Forge.ForgeRepo.t()} | {:error, forge_error()}   # ssh, https, scp-like
end

defmodule Vf.Forge.Capabilities do
  defstruct [:releases, :assets, :protected_branches]
  @type t :: %__MODULE__{releases: boolean(), assets: boolean(), protected_branches: boolean()}
end

defmodule Vf.Forge.ForgeRepo do
  # port: the explicit port of an http(s) remote; nil for ssh and scp-like remotes, and when the URL names no port
  defstruct [:host, :port, :owner, :name]
  @type t :: %__MODULE__{host: String.t(), port: non_neg_integer() | nil, owner: String.t(), name: String.t()}
end

# Plain module contract, exported by each adapter module (ARCHITECTURE §3 rule, not a behaviour):
#   @spec flavour() :: Vf.Forge.flavour()
#   @spec open(Vf.Forge.ForgeRepo.t(), Vf.Forge.transport(), Vf.Forge.secret_source()) ::
#           {:ok, Vf.Forge.handle()} | {:error, Vf.Forge.forge_error()}

defmodule Vf.Forge.Registry do
  defstruct adapters: []                         # the adapter modules, in registration order
  @type t :: %__MODULE__{adapters: [module()]}
  @spec with_defaults() :: t()                   # empty (D19)
  @spec register(t(), module()) :: t()
  @spec open(t(), remote_url :: String.t(), Vf.Forge.transport(), Vf.Forge.secret_source()) ::
          {:ok, Vf.Forge.handle()} | {:error, Vf.Forge.forge_error()}
end
```

## Design

- `detect` order: policy key `forge.flavour`, then known hosts (`github.com`, `gitlab.com`, `codeberg.org` is Forgejo), then `{:unknown, host}`. `{:unknown, host}` gets only git-level operations; release and asset calls return `{:error, {:unsupported, message}}`.
- `Vf.Forge.Registry.with_defaults/0` is an empty registry (D19). In the Rust build this is forced by a crate cycle: the forge crate cannot name the adapters, which depend on it. `vf_cli` registers each adapter with `Vf.Forge.Registry.register/2`. The reason does not hold in Elixir if the adapters sit in `vf_repo` (Review findings).
- Transport: `forge.transport = "cli" | "api"` (default `cli`). Each adapter implements both.
- Token source, in order: `forge.token_env` (default `VF_FORGE_TOKEN`), then keychain `vibeflow/<host>` (planned, K1). The value is never stored in an event, log, message, `inspect` output or serialised form.
- The CLI transport starts its child through `Vf.Exec` and gives the token to that one child process through its CLI env var (`GH_TOKEN`, `GITLAB_TOKEN`, `TEA_TOKEN`), never on argv (NFR-E4).
- `notes_fetch_refspec` is the same for every flavour (git-level).

## Shared adapter tests (apply to every adapter, both transports)

| ID    | Case                                                        | Assertion                                                                               |
| ----- | ----------------------------------------------------------- | --------------------------------------------------------------------------------------- |
| AD-1  | request path and method for `create_release`                | matches the flavour's endpoint table                                                    |
| AD-2  | response parsing of a release                               | `ReleaseRef` populated                                                                  |
| AD-3  | 401 response                                                | `{:error, {:auth, message}}`; token not in the message                                  |
| AD-4  | 404 on `release_exists`                                     | `{:ok, false}`                                                                          |
| AD-5  | upload with a non-ASCII name                                | API: percent-encoded; CLI: usage error, exit 2 (D19)                                    |
| AD-6  | conformance                                                 | FG-7..FG-9                                                                              |
| AD-7  | the adapters are not in `Vf.Forge.Registry.with_defaults/0` | absent until `vf_cli` registers them (D19)                                              |
| AD-8  | both transports, `release_exists`                           | same result                                                                             |
| AD-9  | API transport, token in env                                 | bearer header sent; token absent from logs and errors                                   |
| AD-10 | CLI transport                                               | token in the child's env var, never in argv (scripted runner fake, see Review findings) |
| AD-11 | `forge.transport = api` with no token source                | doctor FAIL naming `VF_FORGE_TOKEN`                                                     |

Each adapter runs the conformance tests (a shared ExUnit module, the Rust conformance macro) on both transports. The CLI transport uses a scripted runner with recorded output; the API transport uses a local mock HTTP server. No test contacts a real forge. Live checks are manual, once per adapter change, with a real token.

## Tests (behaviour)

| ID   | Kind                               | Case                                                               | Assertion                                                                              |
| ---- | ---------------------------------- | ------------------------------------------------------------------ | -------------------------------------------------------------------------------------- |
| FG-1 | ExUnit                             | `parse_remote` for scp-like, https, https with port, ssh with port | owner, name, host correct; `port` is an integer for https with a port, `nil` otherwise |
| FG-2 | ExUnit                             | `detect` known hosts                                               | GitHub, GitLab, Forgejo (codeberg)                                                     |
| FG-3 | ExUnit                             | `detect` with policy override                                      | override wins                                                                          |
| FG-4 | ExUnit                             | unknown host, no override                                          | `{:unknown, host}`, capabilities all false                                             |
| FG-5 | ExUnit                             | `SecretSource` `inspect` and JSON encoding                         | no value leaked (I3)                                                                   |
| FG-6 | ExUnit                             | `Vf.Forge.Registry.open/4` with no factory for the flavour         | `{:error, {:unsupported, message}}` (I2)                                               |
| FG-7 | conformance (shared ExUnit module) | `release_exists` after `create_release`                            | `{:ok, true}`, every adapter and the fake                                              |
| FG-8 | conformance (shared ExUnit module) | `upload_asset` re-upload of the same name                          | identical defined behaviour                                                            |
| FG-9 | conformance (shared ExUnit module) | `capabilities` vs actual behaviour                                 | false capabilities return `{:error, {:unsupported, _}}`                                |

## Invariants

- I1: `detect` is deterministic and total.
- I2: `{:unsupported, _}` is an error value, never a silent no-op.
- I3: Tokens never serialise and never appear in an error message.
- I4: No adapter module calls or depends on another adapter module.
- I5: Local-only commands (`commit`, `status`) never call a forge. Only `push`, `publish` and `doctor` may.
- I6: `ForgeRepo.port` comes from the remote URL only. An adapter that builds an HTTP(S) base URL for a self-hosted host uses the port when it is not `nil` (owner ruling, 2026-11-28).
- I7: `{:usage, _}` is a request the forge cannot take as given (a non-ASCII asset name on the CLI transport, D19); `vf` maps it to exit 2 (C14).

## Non-functional requirements

- NFR-C16-1: Requests time out at 20 s. A 5xx reply is retried once, but only for an idempotent method: GET, HEAD, PUT and DELETE. A POST is never retried (decision 5, agent, 2026-12-01). A POST that the forge completed before it answered 5xx would otherwise be sent again and create a duplicate.
- NFR-C16-2: `Vf.Forge` (the behaviour and its pure functions) has no HTTP client and no process dependency (NFR-E4).

## Acceptance

- [ ] FG-1..FG-9 pass; 100% line and function coverage (`mix test --cover`, NFR-E1).
- [ ] Each adapter passes AD-1..AD-11 and FG-7..FG-9 on both transports (see each adapter spec).

## Out of scope

Merge requests, webhooks, forge-side squash (V1), keychain storage (K1, planned).

## Migration notes

- Crate `vibe_forge` becomes app `vf_repo` with modules under `Vf.Forge` (ARCHITECTURE §2; ADR-E01, ADR-E12).
- Rust `trait Forge` becomes the `Vf.Forge` callbacks; the Rust `Box<dyn Forge>` becomes a `{adapter, state}` handle, and each callback takes `state` first (ARCHITECTURE §3; ADR-E12).
- Rust `trait ForgeFactory` becomes a plain module contract, not a behaviour, as ARCHITECTURE §3 requires for traits it does not list. No ADR-E number covers this choice (Review findings). `open` returns `{:ok, handle} | {:error, _}` so that a stub can refuse (ADR-E11).
- `Result<T, ForgeError>` becomes `{:ok, T} | {:error, forge_error}`. Variant names are kept as tagged tuples; `Result<(), E>` becomes `{:ok, :ok}` (ADR-E12; no ADR-E number covers the error shape, Review findings).
- `enum Flavour` and `enum Transport` become atoms; `Unknown(String)` becomes `{:unknown, host}` (ADR-E12).
- `SecretSource` variants become `{:env_var, name}` and `{:keychain, name}`. Derived Debug and Serialize become `inspect` and JSON encoding, both of which must not show the value (I3; ADR-E02).
- `Option<Flavour>` becomes `flavour() | nil`; `Vec<String>` becomes a list (ADR-E12).
- Structs `ForgeRepo` and `Capabilities` become `Vf.Forge.ForgeRepo` and `Vf.Forge.Capabilities` (ADR-E12).
- `Registry` becomes `Vf.Forge.Registry`, a struct that holds adapter modules; `with_defaults` stays empty (D19; ADR-E12).
- `&mut dyn Read` for upload bytes becomes `Enumerable.t()` of binary chunks, for example `File.stream!/2` (ADR-E02).
- `std::process` becomes `Vf.Exec`, built on `System.cmd/3` or `Port` (ADR-E02, NFR-E4). `ureq`, `rustls` and `serde_json` become no Hex package and the `JSON` module (ADR-E02, NFR-E12).
- `Send + Sync` bounds are removed, because BEAM terms are immutable and are copied between processes (ADR-E02).
- Tests: unit becomes ExUnit; the conformance macro becomes a shared ExUnit module; coverage is 100% lines and functions (NFR-E1; ADR-E09).

## Review findings

- ARCHITECTURE §2 names no app for the forge behaviour in its table. §3 maps `Forge` to `vf_repo`, but the `vf_repo` row does not list it. Owner to confirm the row.
- The four adapters and the fake have no app in ARCHITECTURE §2. This spec puts them in `vf_repo`, next to the behaviour. Owner decision.
- D19 (CONVENTIONS.md, the Rust rulings) keeps `with_defaults` empty because of a crate cycle. In Elixir that cycle does not exist if the adapters sit in `vf_repo`. The ruling stands as written, but its reason is stale. Owner decision.
- ARCHITECTURE §3 says a behaviour exists where a second implementation is planned. `ForgeFactory` has four planned implementations and is not listed there. This spec follows the brief's plain-module rule. Owner to confirm.
- API transport: ADR-E02 names no HTTP client, and NFR-E12 allows no runtime Hex package. OTP `:httpc` is standard library but is not named in ADR-E02. Deferred (owner, 2026-11-30, ADR-E11): not built in milestone 1; the client is chosen when a forge is built. Resolved in wave 2: `:httpc` is the client (`Vf.Forge.Api`), and the API transport is built (see Status).
- Child environment: D19 requires the Gitea CLI child to start with a cleared environment. `System.cmd/3` and `Port` add to the inherited environment, so clearing it needs an explicit unset per name. Resolved (owner, 2026-11-30, ADR-E15; amended 2026-12-01): `Vf.Exec` starts children as `/bin/sh` through a port, with each inherited name set to `false` in its `:env` option (NFR-E4).
- Test seam: AD-10 and the scripted CLI runner need a substitute for `Vf.Exec`. ARCHITECTURE §3 makes `Vf.Exec` a module with one implementation, and no seam is decided.
- Not defined in the Rust spec: `ReleaseRef` fields (AD-2 expects them populated), the `ForgeError` payloads, and the `:not_available` term used by the planned stubs (ADR-E11). This spec uses `{variant, message}` and `:not_available`.
- The vf_forge handover note (kept outside this repository) lists the Hex package `url`, which NFR-E12 and ADR-E02 forbid, and "Depends on: none", while ARCHITECTURE §1 gives `vf_repo` edges to `vf_config` and `vf_git`.
- REQUIREMENTS has no F-group for the forge, and F-2 lists no `forge.*` keys (`forge.flavour`, `forge.transport`, `forge.token_env`) although this spec depends on them.
- ADR-E11 includes `publish` in milestone 1, but the forge release step behind it (S5-publish) is a stub that exits 2. Owner to decide what `vf publish` does for that step in this build.
- Rulings D16 and D19 are recorded only in CONVENTIONS.md. REQUIREMENTS §3 names D1 to D13.
- Empty registry and exit path: with `with_defaults` empty, `Vf.Forge.Registry.open/4` returns `{:unsupported}` (FG-6) for every flavour unless `vf_cli` registers the planned stubs. The stubs return `:not_available`, which exits 2 (ADR-E11). The Rust spec does not say which exit code `:unsupported` gives in `vf`. Owner or architect to decide whether the stubs are registered in this build.
