# Vendored: git_wrapper_ex

- Upstream: https://github.com/joshrotenberg/git_wrapper_ex
- Tag: `v0.7.0`, commit `7fbd2d9c7c84c80be6b562519854eada2b32f72f`
- License: MIT (see `LICENSE`)
- Copied unmodified. The files equal the upstream tree at that commit, with `.git` removed. Check with a clone of the tag, using `diff -r --exclude=.git`.
- Dropped: the optional `forcola` dependency (ADR-E17). Its native shim conflicts with ADR-E02 and ADR-E05.

## How this build uses it

- `vf_git` is the only app that calls it, through `Vf.Git.Wrapper`.
- Every git process runs through `Vf.Git.Runner`, which calls `Vf.Exec`. The library's `:runner` option takes that module.
- The library's own `System.cmd/3` calls in `branches.ex`, `remotes.ex` and `stashes.ex` bypass the runner. `Vf.Git.Wrapper` does not call those functions.
- `cat-file -p` output is trimmed by the library, so `Vf.Git.Wrapper.show_file/3` returns trimmed text.

## Upgrading

Replace this directory with the new tag, run the checks above, and update the commit in this file and in ADR-E17.
