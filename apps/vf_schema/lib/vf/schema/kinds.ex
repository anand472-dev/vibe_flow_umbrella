defmodule Vf.Schema.Kinds do
  @moduledoc """
  Payload structs for the nine event kinds, and the records nested inside them.

  The kinds are `Vf.Schema.Kinds.Command`, `Debug`, `Flow`, `Commit`, `Gate`, `TestRun`,
  `Reconcile`, `Trace` and `Waka`. The nested structs (`Step`, `Release`, `Finding` and so on)
  mirror the Rust `kinds.rs` records. Each field is named as in Rust, and the wire names and
  presence rules are declared in `Vf.Schema.Envelope`, which reads and writes these structs.

  `Trace` is the Rust `heartbeat` payload under its new kind name (F-1). `Waka` has no Rust
  payload. Its fields follow C20's `Vf.Waka.Heartbeat`, because the wire contract has to carry
  them. `Vf.Waka.Ext` lives in `vf_waka`, which depends on this app, so the `vf` extension is
  kept as a map here.

  Structs hold atoms for enum values, `nil` for an unmeasured optional field, and `[]` or `false`
  for an empty list or flag. The wire omits those optional values. A struct does not hold
  `DateTime`s, except the envelope's own `ts` and `recorded_at`.
  """
end

defmodule Vf.Schema.Kinds.Step do
  @moduledoc "One step of a composite command (`command.steps[]`, S1 to S3)."

  defstruct [:name, :command, :exit_code, :duration_ms, :backend]

  @type t :: %__MODULE__{
          name: String.t(),
          command: [String.t()],
          exit_code: non_neg_integer(),
          duration_ms: non_neg_integer(),
          backend: :wrapper | :cli | nil
        }
end

defmodule Vf.Schema.Kinds.RecipeRun do
  @moduledoc "One release recipe run (`release.recipes[]`, S5)."

  defstruct [:name, :step, :exit_code, :duration_ms]

  @type t :: %__MODULE__{
          name: String.t(),
          step: String.t(),
          exit_code: integer(),
          duration_ms: non_neg_integer()
        }
end

defmodule Vf.Schema.Kinds.Release do
  @moduledoc "A release (S5): the version handled, its tag and commit, and the recipes that ran."

  defstruct [:version, :tag, :previous_tag, :commit, :published, recipes: []]

  @type t :: %__MODULE__{
          version: String.t(),
          tag: String.t(),
          previous_tag: String.t() | nil,
          commit: String.t() | nil,
          recipes: [Vf.Schema.Kinds.RecipeRun.t()],
          published: boolean() | nil
        }
end

defmodule Vf.Schema.Kinds.Remap do
  @moduledoc "The attestation remap of a composite invocation's rebases (S2 section 5.3)."

  defstruct [:mapped, dropped: [], content_changed: [], by_patch_id: 0]

  @type t :: %__MODULE__{
          mapped: non_neg_integer(),
          dropped: [String.t()],
          content_changed: [String.t()],
          by_patch_id: non_neg_integer()
        }
end

defmodule Vf.Schema.Kinds.Composite do
  @moduledoc """
  What a composite invocation adds to its `command` event (S2). The invocations of one composite
  share `id`, and the server joins them on it.
  """

  defstruct [:id, :resumes, :remap, :override_msg, moved: []]

  @type t :: %__MODULE__{
          id: String.t(),
          resumes: String.t() | nil,
          moved: [String.t()],
          remap: Vf.Schema.Kinds.Remap.t() | nil,
          override_msg: String.t() | nil
        }
end

defmodule Vf.Schema.Kinds.RefPush do
  @moduledoc "One ref that `vf push` or `vf promote` moved (`command.refs[]`, S1)."

  defstruct [:name, :before, :after, :mode]

  @type t :: %__MODULE__{
          name: String.t(),
          before: String.t() | nil,
          after: String.t() | nil,
          mode: :ff | :lease | :new
        }
end

defmodule Vf.Schema.Kinds.NotesSync do
  @moduledoc "The notes exchange of a push (S1): the remote's notes commit and any conflicts."

  defstruct [:fetched, :merged, conflicts: []]

  @type t :: %__MODULE__{
          fetched: String.t() | nil,
          merged: boolean(),
          conflicts: [String.t()]
        }
end

defmodule Vf.Schema.Kinds.Command do
  @moduledoc """
  The `command` event: one per pipeline run, written last in the record transaction (F4). It
  carries the sanitised argv, how the command ended and what it moved.
  """

  defstruct [
    :command,
    :result,
    :exit_code,
    :duration_ms,
    :findings,
    :notes,
    :composite,
    :release,
    steps: [],
    escape: false,
    refs: [],
    tags: []
  ]

  @type t :: %__MODULE__{
          command: [String.t()],
          result: :pass | :blocked | :override | :stopped | :aborted | :error | :interrupted,
          exit_code: non_neg_integer(),
          duration_ms: non_neg_integer(),
          steps: [Vf.Schema.Kinds.Step.t()],
          escape: boolean(),
          findings: non_neg_integer() | nil,
          refs: [Vf.Schema.Kinds.RefPush.t()],
          tags: [String.t()],
          notes: Vf.Schema.Kinds.NotesSync.t() | nil,
          composite: Vf.Schema.Kinds.Composite.t() | nil,
          release: Vf.Schema.Kinds.Release.t() | nil
        }
end

defmodule Vf.Schema.Kinds.Debug do
  @moduledoc """
  The `debug` event (`vf debug event --data <json-object>`). The payload is the JSON object as
  given, so `fields` is that object and nothing is added to it. Its values must be JSON values.
  """

  defstruct fields: %{}

  @type t :: %__MODULE__{fields: %{String.t() => term()}}
end

defmodule Vf.Schema.Kinds.Trace do
  @moduledoc """
  The `trace` event: vf's own report after a command that changes state, with the run's
  telemetry (the Rust `heartbeat`, F-1). The three telemetry fields are OTLP/JSON export requests,
  so an OTLP tool can read them unchanged. C06 builds them.
  """

  defstruct [:command, :exit_code, :duration_ms, :traces, :logs, :metrics]

  @type t :: %__MODULE__{
          command: String.t(),
          exit_code: non_neg_integer(),
          duration_ms: non_neg_integer(),
          traces: term(),
          logs: term(),
          metrics: term()
        }
end

defmodule Vf.Schema.Kinds.RefMove do
  @moduledoc "One ref a `flow` operation created, moved or deleted (FL3)."

  defstruct [:name, :old, :new]

  @type t :: %__MODULE__{name: String.t(), old: String.t() | nil, new: String.t() | nil}
end

defmodule Vf.Schema.Kinds.StageTimes do
  @moduledoc "The stages of a finished topic branch, in unix seconds (S3)."

  defstruct [:first_commit, :last_commit, :finish_started, :landed, :pushed]

  @type t :: %__MODULE__{
          first_commit: integer() | nil,
          last_commit: integer() | nil,
          finish_started: integer() | nil,
          landed: integer() | nil,
          pushed: integer() | nil
        }
end

defmodule Vf.Schema.Kinds.Lifecycle do
  @moduledoc "A topic branch's lifecycle inside a `flow` event: its start (FL2) and its finish (S3)."

  defstruct [
    :started_at,
    :started_at_source,
    :first_commit_at,
    :finished_at,
    :tat_s,
    :stage_times,
    :commits,
    :branch_added,
    :branch_deleted,
    :branch_files,
    :blocked,
    :overrides,
    :bypasses,
    :rewrites
  ]

  @type t :: %__MODULE__{
          started_at: String.t() | nil,
          started_at_source: :vf_start | :first_seen | nil,
          first_commit_at: String.t() | nil,
          finished_at: String.t() | nil,
          tat_s: integer() | nil,
          stage_times: Vf.Schema.Kinds.StageTimes.t() | nil,
          commits: non_neg_integer() | nil,
          branch_added: non_neg_integer() | nil,
          branch_deleted: non_neg_integer() | nil,
          branch_files: non_neg_integer() | nil,
          blocked: non_neg_integer() | nil,
          overrides: non_neg_integer() | nil,
          bypasses: non_neg_integer() | nil,
          rewrites: non_neg_integer() | nil
        }
end

defmodule Vf.Schema.Kinds.MergeAttested do
  @moduledoc "One merge commit that git-flow created (S4)."

  defstruct [:sha, :resolved_by_hand, :parents_attested, :attested]

  @type t :: %__MODULE__{
          sha: String.t(),
          resolved_by_hand: boolean(),
          parents_attested: boolean(),
          attested: boolean()
        }
end

defmodule Vf.Schema.Kinds.FlowAttested do
  @moduledoc "The ledger writes of one pass-through: git-flow's merges and the remap of its rebases (S4)."

  defstruct [:remap, merges: []]

  @type t :: %__MODULE__{
          merges: [Vf.Schema.Kinds.MergeAttested.t()],
          remap: Vf.Schema.Kinds.Remap.t() | nil
        }
end

defmodule Vf.Schema.Kinds.Flow do
  @moduledoc "The `flow` event: one git-flow operation run by vf (FL1 to FL3, S3 to S5)."

  defstruct [
    :op,
    :command,
    :exit_code,
    :result,
    :sha_before,
    :sha_after,
    :finished,
    :url,
    :step,
    :lifecycle,
    :attested,
    :release,
    refs_changed: [],
    settings_changed: []
  ]

  @type t :: %__MODULE__{
          op:
            :init
            | :clone
            | :start
            | :finish
            | :rename
            | :delete
            | :track
            | :checkout
            | :publish
            | :update
            | :rebase
            | :integrate
            | :config
            | :worktree
            | :other,
          command: String.t(),
          exit_code: integer(),
          result: :pass | :stopped | :error,
          sha_before: String.t() | nil,
          sha_after: String.t() | nil,
          refs_changed: [Vf.Schema.Kinds.RefMove.t()],
          finished: boolean() | nil,
          settings_changed: [String.t()],
          url: String.t() | nil,
          step: String.t() | nil,
          lifecycle: Vf.Schema.Kinds.Lifecycle.t() | nil,
          attested: Vf.Schema.Kinds.FlowAttested.t() | nil,
          release: Vf.Schema.Kinds.Release.t() | nil
        }
end

defmodule Vf.Schema.Kinds.FileDetail do
  @moduledoc "One file of a commit (`commit.files_detail[]`). The path follows `privacy.send_file_paths`."

  defstruct [:path, :added, :deleted, :lines_after]

  @type t :: %__MODULE__{
          path: String.t() | nil,
          added: non_neg_integer(),
          deleted: non_neg_integer(),
          lines_after: non_neg_integer() | nil
        }
end

defmodule Vf.Schema.Kinds.TestCoverage do
  @moduledoc "Coverage percentages, each present when measured (the `coverage` of a report)."

  defstruct [:lines, :functions, :branches]

  @type t :: %__MODULE__{
          lines: number() | nil,
          functions: number() | nil,
          branches: number() | nil
        }
end

defmodule Vf.Schema.Kinds.Commit do
  @moduledoc """
  The `commit` event: one per `vf commit` that got past its preconditions (C1), or one per
  commit that reconcile classified (C5). `message_source` records where the message came from
  (`human` or `agent:<name>`, ADR-0004). It is new in this contract and has no Rust field.

  The struct has 32 flat fields, as the Rust record does. The wire is flat too, so the count is
  kept rather than split into nested structs.
  """

  # credo:disable-for-next-line Credo.Check.Warning.StructFieldAmount
  defstruct [
    :sha,
    :parent,
    :result,
    :added,
    :deleted,
    :files,
    :step,
    :excluded_added,
    :excluded_deleted,
    :excluded_files,
    :override_msg,
    :max_lines,
    :max_files,
    :coverage,
    :threshold,
    :coverages,
    :thresholds,
    :tests_passed,
    :test_run_id,
    :notes_tip,
    :detected_latency_s,
    :reflog_op,
    :rewritten_from,
    :via_event,
    :exit_code,
    :duration_ms,
    :message_source,
    files_detail: [],
    rules_failed: [],
    attested: false,
    merge: false,
    recovered: false
  ]

  @type t :: %__MODULE__{
          sha: String.t() | nil,
          parent: String.t() | nil,
          result: :pass | :override | :blocked | :error | :bypass | :rewrite,
          added: non_neg_integer(),
          deleted: non_neg_integer(),
          files: non_neg_integer(),
          files_detail: [Vf.Schema.Kinds.FileDetail.t()],
          step: String.t() | nil,
          excluded_added: non_neg_integer() | nil,
          excluded_deleted: non_neg_integer() | nil,
          excluded_files: non_neg_integer() | nil,
          rules_failed: [String.t()],
          override_msg: String.t() | nil,
          max_lines: non_neg_integer() | nil,
          max_files: non_neg_integer() | nil,
          coverage: number() | nil,
          threshold: number() | nil,
          coverages: Vf.Schema.Kinds.TestCoverage.t() | nil,
          thresholds: Vf.Schema.Kinds.TestCoverage.t() | nil,
          tests_passed: boolean() | nil,
          test_run_id: String.t() | nil,
          attested: boolean(),
          notes_tip: String.t() | nil,
          detected_latency_s: non_neg_integer() | nil,
          reflog_op: atom() | nil,
          rewritten_from: String.t() | nil,
          merge: boolean(),
          recovered: boolean(),
          via_event: String.t() | nil,
          exit_code: integer(),
          duration_ms: non_neg_integer(),
          message_source: String.t() | nil
        }
end

defmodule Vf.Schema.Kinds.GateRule do
  @moduledoc "One rule of a gate evaluation (`gate.rules[]`)."

  defstruct [:id, :outcome, :measured, :limit]

  @type t :: %__MODULE__{
          id: String.t(),
          outcome: :pass | :fail | :overridden | :skipped,
          measured: number() | nil,
          limit: number() | nil
        }
end

defmodule Vf.Schema.Kinds.Gate do
  @moduledoc "The `gate` event: one evaluation of a gate's rules (C2)."

  defstruct [:context, :result, :override_msg, rules: []]

  @type t :: %__MODULE__{
          context: :commit | :test | :push | :sync | :finish,
          result: :pass | :override | :blocked,
          override_msg: String.t() | nil,
          rules: [Vf.Schema.Kinds.GateRule.t()]
        }
end

defmodule Vf.Schema.Kinds.TestCounts do
  @moduledoc "Test counts read from a report file (the `tests` of a `test_run`)."

  defstruct [:passed, :failed, :skipped]

  @type t :: %__MODULE__{
          passed: non_neg_integer(),
          failed: non_neg_integer(),
          skipped: non_neg_integer()
        }
end

defmodule Vf.Schema.Kinds.TestFingerprint do
  @moduledoc "What a test run depended on, as `sha256:<hex16>` hashes. Values are never sent."

  defstruct [:recipe, :toolchain, :env, :policy]

  @type t :: %__MODULE__{
          recipe: String.t(),
          toolchain: String.t(),
          env: String.t(),
          policy: String.t()
        }
end

defmodule Vf.Schema.Kinds.TestRun do
  @moduledoc """
  The `test_run` event: one run of the test recipe, with the check recipe before it (C3).

  `failed_apps` names the workspace members whose tests failed, one entry each (C08 I6). It
  is empty when the report names none, and the wire omits it then.
  """

  defstruct [
    :context,
    :recipe,
    :check_recipe,
    :check_exit_code,
    :index_tree,
    :worktree_tree,
    :fingerprint,
    :tests,
    :coverage,
    :exit_code,
    :duration_ms,
    :report_source,
    flaky: [],
    failed_apps: []
  ]

  @type t :: %__MODULE__{
          context: :commit | :test | :push | :sync | :finish,
          recipe: String.t(),
          check_recipe: String.t() | nil,
          check_exit_code: integer() | nil,
          index_tree: String.t(),
          worktree_tree: String.t(),
          fingerprint: Vf.Schema.Kinds.TestFingerprint.t(),
          tests: Vf.Schema.Kinds.TestCounts.t() | nil,
          coverage: Vf.Schema.Kinds.TestCoverage.t() | nil,
          flaky: [String.t()],
          failed_apps: [String.t()],
          exit_code: integer(),
          duration_ms: non_neg_integer(),
          report_source: :report_json | :last_line | nil
        }
end

defmodule Vf.Schema.Kinds.Finding do
  @moduledoc "One finding of reconcile (C5): a ref move, a discard or a deleted branch that vf did not record."

  defstruct [
    :class,
    :name,
    :sha,
    :reflog_op,
    :rewritten_from,
    :dropped,
    :dropped_attested,
    :orphan_event_id,
    :command,
    :via_event
  ]

  @type t :: %__MODULE__{
          class: :bypass | :rewrite | :foreign | :discard | :deleted | :orphan,
          name: String.t(),
          sha: String.t() | nil,
          reflog_op: atom(),
          rewritten_from: String.t() | nil,
          dropped: non_neg_integer() | nil,
          dropped_attested: non_neg_integer() | nil,
          orphan_event_id: String.t() | nil,
          command: String.t() | nil,
          via_event: String.t() | nil
        }
end

defmodule Vf.Schema.Kinds.Reconcile do
  @moduledoc "The `reconcile` event: written only when there are findings, a baseline or lost cursors (C5)."

  defstruct [
    :cursor_advanced,
    :baseline,
    :refs_scanned,
    :duration_ms,
    findings: [],
    cursor_lost: []
  ]

  @type t :: %__MODULE__{
          findings: [Vf.Schema.Kinds.Finding.t()],
          cursor_advanced: boolean(),
          cursor_lost: [String.t()],
          baseline: boolean(),
          refs_scanned: non_neg_integer(),
          duration_ms: non_neg_integer()
        }
end

defmodule Vf.Schema.Kinds.Waka do
  @moduledoc """
  The `waka` event: one WakaTime-shape heartbeat that vf built from a git-process event (C20).
  The fields are C20's `Vf.Waka.Heartbeat`. `type` and `category` are atoms, and the wire carries
  the WakaTime strings (`"running tests"` for `:running_tests`). `vf` is the extension object
  (`Vf.Waka.Ext`), kept as a map because that struct lives in `vf_waka`.
  """

  defstruct [
    :entity,
    :type,
    :time,
    :category,
    :project,
    :branch,
    :language,
    :is_write,
    :lines,
    :lineno,
    :cursorpos,
    :human_line_changes,
    :plugin,
    :vf,
    dependencies: []
  ]

  @type t :: %__MODULE__{
          entity: String.t(),
          type: :file | :app | :url | :domain,
          time: float(),
          category: :coding | :building | :debugging | :running_tests | :code_reviewing | nil,
          project: String.t() | nil,
          branch: String.t() | nil,
          language: String.t() | nil,
          is_write: boolean() | nil,
          lines: non_neg_integer() | nil,
          lineno: non_neg_integer() | nil,
          cursorpos: non_neg_integer() | nil,
          dependencies: [String.t()],
          human_line_changes: non_neg_integer() | nil,
          plugin: String.t(),
          vf: map()
        }
end
