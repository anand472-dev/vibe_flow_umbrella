# Changelog

Each change writes its entry in its own PR, before merge. The release version is computed by `vf_changelog`, which is not built yet, so entries are written by hand until it is.

## Unreleased

- minor: `vf doctor` runs the tool, repository, policy, delivery and forge checks, one PASS, WARN or FAIL line each. `Vf.Config.value/2` is added, and a transporter sink needs a `command` argv list. `Vf.Forge.Registry.lookup/2` is added, and the forge stubs gain `cli/0` and `auth_probe/2`.
- patch: the grilled decisions are recorded in `design/ARCHITECTURE.md` and `design/DECISIONS.md`: `vf` owns `Vf.Application`, the changelog and the test-mock app are added, and ADR-E06 is deferred.
- minor: `vf_ledger` (C07) is added: attestation notes in `refs/notes/vibeflow`, the reads and health, the staged note write (`stage_note/2`, `write_in_tx/3`, `discard/2`) and the attested cache. Git goes through a `Vf.Git.Backend` module that the ledger struct holds.
- patch: the ledger tests run on the git wrapper, with a shared template repository.
- minor: `vf_pipeline` (C06) is added: `Vf.Pipeline.run/3`, the run order and the exit codes, the record step as one batch frame (the trace, the kind events the action emitted, the `waka` events, and the `command` event last), the interrupt contract, `sanitise/2`, the trace builder and the reflog message. The spool, the flush kick, the waka builder, the reconcile slot and the interrupt count are seams that the entry app wires in.
- minor: `vf` gets the pipeline's interrupt count: `Vf.Main.run_action/3` runs a `Vf.Pipeline.Action` with the count of `Vf.Interrupt`, and `vf` depends on `vf_pipeline`. No command is routed to it yet, because no action is built and no spool is built, so a record is refused.
- minor: an action can print through the pipeline: `Vf.Pipeline.Cx.say/2` adds text to the context, and `Vf.Pipeline.run/3` prints it on standard output when the run passes (exit 0), so read-only commands print their result and still record a trace. A run that does not pass prints nothing on standard output.
- minor: `vf_flow` (C11) is added: the topic branch model read from the repository's `gitflow.*` keys, and the verbs `init`, `start`, `status`, `log`, `delete`, `rename` and `promote`, each a pipeline action. `update`, `integrate`, `config` and `clone` are not built; `FB-11` waits for the reconcile slot (C10).
- minor: `vf_spool` (C04) is added: `open_spool/1` takes the writer lock and migrates the spool, `open_spool_read_only/1` never creates, `detect/1` picks the actor, and `write_batch/2` writes one batch frame with one `fsync`, the contract the pipeline records through. The state directory order and the human id are not set here; the caller fills them.
- minor: `vf_sign` is added: `Vf.Sign.commit_tree_flag/3` maps the signing flags of `vf commit` to `commit-tree` arguments, `commit_tree/5` tags a signer failure `signing_failed`, and `signature/3` names a commit's `%G?` status. `Vf.Git.Backend` gains `commit_index_signed/4` and `commit_signature/2`.
- minor: `vf init`, `vf start`, `vf log` and `vf delete` run as pipeline actions. `vf` opens the writable spool for each run, and a spool that cannot be opened exits 75 with its path on stderr. `Vf.Pipeline.run/3` prints the config warnings of the policy it loads itself as `WARN` lines on stderr. `status`, `rename` and `promote` are not routed yet.
