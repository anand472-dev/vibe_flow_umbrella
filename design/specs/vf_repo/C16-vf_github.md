# C16 vf_github (adapter)

> Amendment, 2026-12-04 (owner decision): the endpoint table gains four pull request rows, and the adapter calls all four. `vf integrate` needs them to open the review request (create; when the forge answers 422 because the request already exists, find it by head and base), to read its state (get) and to read its reviews (list reviews). The CLI column is the `gh api` form of each call. The CLI transport is not built in this build, so those calls are not exercised. None of the four is verified against a live host.

Migrated from the Rust build's C16 GitHub spec. Elixir app(s): vf_repo (adapter; ARCHITECTURE §2 assigns no app). Built in wave 2 (see Status); the planned stub it replaced exited 2 (ADR-E11). Verified against docs.github.com (2026-11-27).

Module: `Vf.Forge.GitHub`. Group: C16. Kind: adapter. Status: built in wave 2, both transports: the CLI (`gh`, through `Vf.Exec`) and the API (`Vf.Forge.Api`, `:httpc`, to `api.github.com` and `uploads.github.com`). Protected branches are unsupported on both (V2: the callback carries no branch name). `gh` 2.93.0 is installed on the build machine. Not verified live: the live tests against a throwaway repository are not run, because the owner has not created that repository yet (Q11), so the live check before merge is still open. The deferral notes in Depends on, Public API, Migration notes and Review findings are superseded by this line.

Decision 7 of the implementing agent (2026-12-01; not an owner ruling): the same-name asset lookup (`GET .../releases/{id}/assets`) and delete (`DELETE .../releases/assets/{asset_id}`) are rows of the endpoint table below. Neither is verified against a live host.

## Purpose

The GitHub adapter for `Vf.Forge`. Implements both transports. Default host `github.com`.

## Depends on (umbrella apps)

`vf_repo` (`Vf.Forge`). External: none (NFR-E12). The API transport uses `Vf.Forge.Api` (`:httpc`, ADR-E02). The CLI transport uses `gh`, started through `Vf.Exec` (NFR-E4).

## Transports and endpoints

| Operation          | CLI (`gh`)                                                         | API                                                                         |
| ------------------ | ------------------------------------------------------------------ | --------------------------------------------------------------------------- |
| create release     | `gh api -X POST repos/{o}/{r}/releases`                            | `POST /repos/{o}/{r}/releases`                                              |
| get by tag         | `gh api repos/{o}/{r}/releases/tags/{tag}`                         | `GET /repos/{o}/{r}/releases/tags/{tag}`                                    |
| upload asset       | `gh release upload`                                                | `POST https://uploads.github.com/repos/{o}/{r}/releases/{id}/assets?name=…` |
| list assets        | not used: `gh release upload --clobber` replaces a same-name asset | `GET /repos/{o}/{r}/releases/{id}/assets` (not verified live)               |
| delete asset       | not used (see above)                                               | `DELETE /repos/{o}/{r}/releases/assets/{asset_id}` (not verified live)      |
| protected branches | `gh api repos/{o}/{r}/branches/{b}/protection`                     | `GET /repos/{o}/{r}/branches/{b}/protection` (update is `PUT`)              |
| auth probe         | `gh api user`                                                      | `GET /user`                                                                 |
| create pull request | `gh api -X POST repos/{o}/{r}/pulls`                               | `POST /repos/{o}/{r}/pulls` (not verified live)                             |
| find open pull request | `gh api 'repos/{o}/{r}/pulls?state=open&head={o}:{source}&base={target}'` | `GET /repos/{o}/{r}/pulls?state=open&head={o}:{source}&base={target}` (not verified live) |
| get pull request   | `gh api repos/{o}/{r}/pulls/{number}`                              | `GET /repos/{o}/{r}/pulls/{number}` (not verified live)                     |
| list reviews       | `gh api repos/{o}/{r}/pulls/{number}/reviews`                      | `GET /repos/{o}/{r}/pulls/{number}/reviews` (not verified live)             |

Verified: release create and get-by-tag; assets upload to `uploads.github.com` under `/repos/{owner}/{repo}/releases/{release_id}/assets`; branch protection `GET` and `PUT` on `/repos/{owner}/{repo}/branches/{branch}/protection`.

Not verified against a live host: the asset list and asset delete rows (the API transport's same-name replacement, which lists the release's assets and deletes the one with the name before the upload), and the four pull request rows.

## Token and doctor

- Source: `forge.token_env` (default `VF_FORGE_TOKEN`). The CLI transport passes it as `GH_TOKEN` to the child only, through the `env` option of `Vf.Exec`.
- `MIN_VERSION` (`gh`): set when the CLI transport is first implemented; checked by doctor.
- Doctor auth probe: `GET /user`.

## Public API

`Vf.Forge.GitHub` exports `flavour/0`, `cli/0` (the `gh` binary and its minimum version), `auth_probe/1` and `open/4` (repository, transport, token, options). `vf_cli` registers it through `Vf.Forge.Registry.register/2` (D19). Apart from the `Vf.Forge` callbacks, nothing else is public. The planned stub that exited 2 is gone; the module is built (see Status).

```elixir
defmodule Vf.Forge.GitHub do
  @behaviour Vf.Forge

  @spec flavour() :: :github
  def flavour, do: :github

  @spec open(Vf.Forge.ForgeRepo.t(), Vf.Forge.transport(), String.t() | nil, keyword()) ::
          {:ok, t()} | {:error, Vf.Forge.forge_error()}
end
```

## Invariants

- I1: Both transports return the same `ReleaseRef` for the same forge state (AD-8).
- I2: The token reaches the child only through `GH_TOKEN` (CLI) or the `Authorization` header (API), never argv, logs or errors (AD-9, AD-10).
- I3: Endpoints and paths are the ones in the table above; changing one is a spec change first.

## Tests

| ID          | Kind                               | Case                                       | Assertion                 |
| ----------- | ---------------------------------- | ------------------------------------------ | ------------------------- |
| GH-1        | ExUnit                             | asset upload URL uses `uploads.github.com` | matches the verified path |
| GH-2        | ExUnit                             | `protected_branches` on `PUT` vs `GET`     | update uses `PUT`         |
| AD-1..AD-11 | per `C16-vf_forge`                 | shared adapter list, both transports       | pass                      |
| FG-7..FG-9  | conformance (shared ExUnit module) | via `Vf.Forge`                             | pass                      |

## Non-functional requirements

- NFR-C16-GH-1: Requests inherit NFR-C16-1 from `Vf.Forge` (20 s timeout; one retry on 5xx for GET, HEAD, PUT and DELETE, never for POST, decision 5 of `C16-vf_forge`).

## Acceptance

- [ ] GH-1, GH-2, AD-1..AD-11, FG-7..FG-9 pass on both transports; 100% line and function coverage (NFR-E1).
- [ ] Live check: one create and one asset upload on a test repo, with a real token, before merge (manual).

## Out of scope

Merge requests, webhooks, and forge features beyond release and asset publishing (V1, planned).

## Migration notes

- The Rust GitHub crate becomes module `Vf.Forge.GitHub` in app `vf_repo` (ADR-E01, ADR-E12). The flavour spelling `GitHub` follows the Rust `Flavour` variant.
- `pub struct GithubFactory;` becomes a module that exports `flavour/0` and `open/4` (it was `open/3` until 2026-12-04). This is the plain-module rule of ARCHITECTURE §3; no ADR-E number covers it.
- `ureq`, `rustls` and `serde_json` become no Hex package and the `JSON` module (ADR-E02, NFR-E12). The HTTP client for the API transport is deferred (ADR-E11).
- `gh` child process started through `Vf.Exec`, with the token in its `env` option (ADR-E02, NFR-E4).
- `Registry::register` becomes `Vf.Forge.Registry.register/2`, called by `vf_cli` (D19; ADR-E12).
- The planned stub exits 2 with "not available in this build" (ADR-E11).
- Tests: unit becomes ExUnit; the conformance macro becomes a shared ExUnit module; coverage is 100% lines and functions (NFR-E1; ADR-E09).

## Review findings

- Naming: this unit's handover is `../handover/vf_github.md`.
- The handover lists the Hex packages `ureq`, `rustls` and `jason`. NFR-E12 and ADR-E02 allow no runtime Hex package, and `JSON` ships with Elixir 1.18.
- API transport HTTP client: deferred (owner, 2026-11-30, ADR-E11). The uploads host needs the same client.
- ARCHITECTURE §2 assigns no app to the adapter. This spec places it in `vf_repo`, as the `Vf.Forge` spec does. Owner to confirm.
- The manual live check is not run in this build. It is an owner-run step before merge.
