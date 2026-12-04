# Design document template

Every app has one design document, `design/<app>.md`, named after the app (for example `design/vf_flow.md`). The app's README links to it under its Design section. This file is the template: copy the headings and their order, and keep the numbering, so every document reads the same way. Remove a section only when it truly does not apply, and say so in one line.

Write for someone who will change the code. State what the code does and where, not what it was meant to do. When the code and a decision disagree, say so in §9.

## Template

```markdown
# <app name>

Status: <built, partly built, or not built>. Checked against `apps/<app>` on <YYYY-MM-DD>.

## 1. Purpose

One paragraph: what the app does, why it exists in the flow, what it owns, and what it does not own.

## 2. Public interface

| Entry point        | Kind     | Arguments and result                                      | Exit code or error    |
| ------------------ | -------- | --------------------------------------------------------- | --------------------- |
| `Vf.Example.run/2` | function | `(cx, args)` returns `{:ok, value}` or `{:error, reason}` | `reason` shapes in §5 |

Commands the app adds to `vf` are listed here with their arguments, their output and their exit codes.

## 3. Behaviour

Numbered rules. Each rule is a statement the tests check.

| Rule | Statement                                           | Enforced in         | Tested in                  |
| ---- | --------------------------------------------------- | ------------------- | -------------------------- |
| R1   | A missing file is an error, and nothing is written. | `lib/vf/example.ex` | `test/vf/example_test.exs` |

## 4. State and files

What the app reads and writes: git refs and notes, files, directories, environment variables. Name each one, its owner, and when it is written.

| Location | Kind | Written by | When |
| -------- | ---- | ---------- | ---- |

## 5. Errors

The error shapes the app returns, the exit code each one maps to, and the text the user sees.

## 6. Dependencies

- **Depends on:** the apps this one calls, with the reason for each.
- **Used by:** the apps that call this one, with the reason for each.

Both lists are checked against the `mix.exs` files.

## 7. Decisions

The ADR-E and D numbers that govern this app, one line each. A decision lives in `design/DECISIONS.md`; this section only points to it.

## 8. Tests

- Run: `cd apps/<app> && MIX_ENV=test mix coveralls` (the gate is 100%).
- Test files and fixtures, one line each.
- What the tests do not cover, if anything.

## 9. Not built and known gaps

One line per gap: planned behaviour that the code does not have, stubs, and places where this document and the code disagree. Remove a line when the code catches up.
```

## Rules for writing a document

- **Facts come from the code.** Each claim in §2, §3 and §4 names a module or a file. A claim with no file behind it does not go in.
- **One table style.** Use the template's tables. `dprint fmt` aligns them.
- **Rules are numbered.** Cite a rule as `R1` within its own document. Other documents cite it as `<app>.R1`.
- **Links resolve.** Link only to files that exist in the repository: `design/`, `apps/`, `docs/`.
- **No outside references.** Do not name another project's files, a predecessor implementation, or a document that is not in this repository.
- **Decisions are cited, not copied.** Write the number and its one-line effect; the full text stays in `design/DECISIONS.md`.
- **Date every status.** The status line gives the date the code was checked.
