# vf_sign

The signing flag of `vf commit`. `Vf.Sign` maps the flag to `git commit-tree` arguments: `-S` when it is on, `--no-gpg-sign` when it is off, and, when it is unset, the effective git config (`commit.gpgsign` and `user.signingkey`, local then global). A signer failure is reported as `signing_failed`, and `signature/3` names a commit's signature status. Git does the signing; the app never holds or reads a private key. Version 0.1.0. Status: built.

## Public entry points

- `Vf.Sign.commit_tree_flag/3`: `:on` gives `["-S"]`, `:off` gives `["--no-gpg-sign"]`, and `:unset` reads the repository's signing configuration.
- `Vf.Sign.commit_tree/5`: makes a commit with `git commit-tree`. A signer failure is `{:signing_failed, code, output}`.
- `Vf.Sign.signature/3`: reads a commit's signature status, named from git's `%G?` letter (`:good`, `:bad`, `:none` and the others).

## Depends on

- `vf_interface`
- Test only: `vf_git`, `vf_testrepo`

## Used by

- `vf_commit`

## Tests

`cd apps/vf_sign && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

No design document covers `vf_sign`. Its caller is the commit write step in `vf_commit`, and the data flow of a state-changing command is in [ARCHITECTURE.md](../../design/ARCHITECTURE.md) section 6.
