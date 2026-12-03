# Changelog

Each change writes its entry in its own PR, before merge. The release version is computed by `vf_changelog`, which is not built yet, so entries are written by hand until it is.

## Unreleased

- minor: `vf doctor` runs the tool, repository, policy, delivery and forge checks, one PASS, WARN or FAIL line each. `Vf.Config.value/2` is added, and a transporter sink needs a `command` argv list. `Vf.Forge.Registry.lookup/2` is added, and the forge stubs gain `cli/0` and `auth_probe/2`.
- patch: the grilled decisions are recorded in `design/ARCHITECTURE.md` and `design/DECISIONS.md`: `vf` owns `Vf.Application`, the changelog and the test-mock app are added, and ADR-E06 is deferred.
- minor: `vf_ledger` (C07) is added: attestation notes in `refs/notes/vibeflow`, the reads and health, the staged note write (`stage_note/2`, `write_in_tx/3`, `discard/2`) and the attested cache. Git goes through a `Vf.Git.Backend` module that the ledger struct holds.
- patch: the ledger tests run on the git wrapper, with a shared template repository.
