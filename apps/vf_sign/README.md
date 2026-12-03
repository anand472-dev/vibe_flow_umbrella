# vf_sign

`vf_sign` gives `vf commit` its signing flag. It maps the flag to `git commit-tree` arguments (`-S`, `--no-gpg-sign`, or, when the flag is unset, the repository's `commit.gpgsign` and `user.signingkey`), reports a signer failure as `signing_failed`, and names a commit's signature status. Git does the signing, and the app never holds or reads a private key. Status: built. No umbrella app in this build depends on it or calls it.

## Public entry points

- `Vf.Sign.commit_tree_flag/3`: `:on` gives `["-S"]`, `:off` gives `["--no-gpg-sign"]`, and `:unset` reads the repository's signing configuration.
- `Vf.Sign.commit_tree/5`: makes the commit with `git commit-tree`. A signer failure is `{:signing_failed, code, output}`.
- `Vf.Sign.signature/3`: reads a commit's signature status, named from git's `%G?` letter (`:good`, `:bad`, `:none` and the others).

## Depends on

`vf_interface`. Test only: `vf_git`, `vf_testrepo`.

## Used by

None.

## Tests

Run `mix test` in `apps/vf_sign`. Coverage threshold: `minimum_coverage` 100 in `coveralls.json`.

## Design

No design document covers `vf_sign`. The nearest is [design/vf_interface.md](../../design/vf_interface.md) §2, which says the GPG signing block belongs to the commit action.
