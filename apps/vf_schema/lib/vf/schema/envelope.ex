defmodule Vf.Schema.Envelope do
  @moduledoc """
  The event envelope v1 (design §11.1): the fields every event carries, and its JSON encoding.

  ## Wire format

    * Keys are the Rust build's field names. An optional field that is not measured is omitted,
      never written as `null`. A list that is empty, or a flag that is `false`, is omitted where
      the Rust build omits it. Optional fields keep the Rust `skip_serializing_if` rules.
    * `ts` and `recorded_at` are ISO 8601 in UTC with millisecond precision, for example
      `2026-11-23T10:14:03.512Z`. That is the Rust build's RFC 3339 form. A `DateTime` with finer
      precision is truncated on write, so a value round-trips only at millisecond precision.
    * `repo` is the object `{"id": "r:<hash>"}` and `backend` the object `{"git": "cli"}`, as in
      the Rust build. The in-memory values are the id text and the atom. The Rust `name` and
      `fallbacks` fields are not carried.
    * `kind` and enum values are snake case, except the reflog operation, the started-at source
      and the report source, which are kebab case, as in Rust. The `waka` category uses the
      WakaTime strings, such as `"running tests"`.
    * `data` is the payload object. A `debug` payload is the object as given.
    * Keys are not written in Rust field order. Elixir maps do not keep field order, and the
      output order is not fixed. Byte-for-byte comparison with Rust output does not hold, so
      the golden fixtures compare decoded values.

  ## Reading

  Unknown fields are ignored at every level, so a newer writer does not break an older reader.
  A missing required field, a value of the wrong type, an unknown kind or invalid JSON is an
  error: `{:error, reason}`, where `reason` names the field. The result of a round trip is
  `from_json(to_json(e)) == {:ok, e}` for every kind (I1).
  """

  alias Vf.Schema.Actor
  alias Vf.Schema.Kinds

  defstruct [
    :v,
    :id,
    :ts,
    :recorded_at,
    :seq,
    :kind,
    :machine,
    :actor,
    :repo,
    :branch,
    :branch_instance,
    :worktree,
    :vf_version,
    :backend,
    :data
  ]

  @type t :: %__MODULE__{
          v: pos_integer(),
          id: String.t(),
          ts: DateTime.t(),
          recorded_at: DateTime.t(),
          seq: non_neg_integer(),
          kind: Vf.Schema.kind(),
          machine: String.t(),
          actor: Actor.t(),
          repo: String.t() | nil,
          branch: String.t() | nil,
          branch_instance: String.t() | nil,
          worktree: String.t() | nil,
          vf_version: String.t(),
          backend: :wrapper | :cli | nil,
          data: Vf.Schema.data()
        }

  @kinds [:command, :debug, :flow, :commit, :gate, :test_run, :reconcile, :trace, :waka]
  @backends [:wrapper, :cli]
  @gate_contexts [:commit, :test, :push, :sync, :finish]

  @reflog_ops [
    :commit,
    :commit_initial,
    :commit_amend,
    :commit_merge,
    :reset,
    :rebase,
    :merge,
    :pull,
    :cherry_pick,
    :revert,
    :branch_create,
    :branch_rename,
    :vf,
    :am,
    :branch,
    :update_ref,
    :unknown
  ]

  @payloads %{
    command: Kinds.Command,
    debug: Kinds.Debug,
    flow: Kinds.Flow,
    commit: Kinds.Commit,
    gate: Kinds.Gate,
    test_run: Kinds.TestRun,
    reconcile: Kinds.Reconcile,
    trace: Kinds.Trace,
    waka: Kinds.Waka
  }

  # Each entry is {struct field, wire name, type, presence rule}. The presence rules are:
  #   :req         always written; required when reading
  #   :opt         written when not nil
  #   :skip_empty  written when the list is not empty
  #   :skip_false  written when the flag is true
  #   :skip_zero   written when the count is not zero
  # The types are scalars (:str, :int, :num, :bool, :any, :datetime, :repo, :backend), enums
  # ({:enum, :snake | :kebab | :spaced, atoms}), nested structs ({:struct, module}) and lists
  # ({:list, type}). The debug payload is the whole object, so it has no entry here.

  @envelope_fields [
    {:v, "v", :int, :req},
    {:id, "id", :str, :req},
    {:ts, "ts", :datetime, :req},
    {:recorded_at, "recorded_at", :datetime, :req},
    {:seq, "seq", :int, :req},
    {:kind, "kind", :kind, :req},
    {:machine, "machine", :str, :req},
    {:actor, "actor", {:struct, Actor}, :req},
    {:repo, "repo", :repo, :opt},
    {:branch, "branch", :str, :opt},
    {:branch_instance, "branch_instance", :str, :opt},
    {:worktree, "worktree", :str, :opt},
    {:vf_version, "vf_version", :str, :req},
    {:backend, "backend", :backend, :opt}
  ]

  @wire_fields %{
    Actor => [
      {:kind, "kind", {:enum, :snake, [:human, :agent, :mixed, :ci, :unknown]}, :req},
      {:human, "human", :str, :opt},
      {:agent, "agent", :str, :opt},
      {:agent_session, "agent_session", :str, :opt},
      {:interactive, "interactive", :bool, :opt},
      {:detected_by, "detected_by", {:list, :str}, :req}
    ],
    Kinds.Step => [
      {:name, "name", :str, :req},
      {:command, "command", {:list, :str}, :req},
      {:exit_code, "exit_code", :int, :req},
      {:duration_ms, "duration_ms", :int, :req},
      {:backend, "backend", :backend, :opt}
    ],
    Kinds.RecipeRun => [
      {:name, "name", :str, :req},
      {:step, "step", :str, :req},
      {:exit_code, "exit_code", :int, :req},
      {:duration_ms, "duration_ms", :int, :req}
    ],
    Kinds.Release => [
      {:version, "version", :str, :req},
      {:tag, "tag", :str, :req},
      {:previous_tag, "previous_tag", :str, :opt},
      {:commit, "commit", :str, :opt},
      {:recipes, "recipes", {:list, {:struct, Kinds.RecipeRun}}, :skip_empty},
      {:published, "published", :bool, :opt}
    ],
    Kinds.Remap => [
      {:mapped, "mapped", :int, :req},
      {:dropped, "dropped", {:list, :str}, :skip_empty},
      {:content_changed, "content_changed", {:list, :str}, :skip_empty},
      {:by_patch_id, "by_patch_id", :int, :skip_zero}
    ],
    Kinds.Composite => [
      {:id, "id", :str, :req},
      {:resumes, "resumes", :str, :opt},
      {:moved, "moved", {:list, :str}, :skip_empty},
      {:remap, "remap", {:struct, Kinds.Remap}, :opt},
      {:override_msg, "override_msg", :str, :opt}
    ],
    Kinds.RefPush => [
      {:name, "ref", :str, :req},
      {:before, "before", :str, :opt},
      {:after, "after", :str, :opt},
      {:mode, "mode", {:enum, :snake, [:ff, :lease, :new]}, :req}
    ],
    Kinds.NotesSync => [
      {:fetched, "fetched", :str, :opt},
      {:merged, "merged", :bool, :req},
      {:conflicts, "conflicts", {:list, :str}, :skip_empty}
    ],
    Kinds.Command => [
      {:command, "command", {:list, :str}, :req},
      {:result, "result",
       {:enum, :snake, [:pass, :blocked, :override, :stopped, :aborted, :error, :interrupted]},
       :req},
      {:exit_code, "exit_code", :int, :req},
      {:duration_ms, "duration_ms", :int, :req},
      {:steps, "steps", {:list, {:struct, Kinds.Step}}, :skip_empty},
      {:escape, "escape", :bool, :skip_false},
      {:findings, "findings", :int, :opt},
      {:refs, "refs", {:list, {:struct, Kinds.RefPush}}, :skip_empty},
      {:tags, "tags", {:list, :str}, :skip_empty},
      {:notes, "notes", {:struct, Kinds.NotesSync}, :opt},
      {:composite, "composite", {:struct, Kinds.Composite}, :opt},
      {:release, "release", {:struct, Kinds.Release}, :opt}
    ],
    Kinds.Trace => [
      {:command, "command", :str, :req},
      {:exit_code, "exit_code", :int, :req},
      {:duration_ms, "duration_ms", :int, :req},
      {:traces, "traces", :any, :req},
      {:logs, "logs", :any, :req},
      {:metrics, "metrics", :any, :req}
    ],
    Kinds.RefMove => [
      {:name, "ref", :str, :req},
      {:old, "old", :str, :opt},
      {:new, "new", :str, :opt}
    ],
    Kinds.StageTimes => [
      {:first_commit, "first_commit", :int, :opt},
      {:last_commit, "last_commit", :int, :opt},
      {:finish_started, "finish_started", :int, :opt},
      {:landed, "landed", :int, :opt},
      {:pushed, "pushed", :int, :opt}
    ],
    Kinds.Lifecycle => [
      {:started_at, "started_at", :str, :opt},
      {:started_at_source, "started_at_source", {:enum, :kebab, [:vf_start, :first_seen]}, :opt},
      {:first_commit_at, "first_commit_at", :str, :opt},
      {:finished_at, "finished_at", :str, :opt},
      {:tat_s, "tat_s", :int, :opt},
      {:stage_times, "stage_times", {:struct, Kinds.StageTimes}, :opt},
      {:commits, "commits", :int, :opt},
      {:branch_added, "branch_added", :int, :opt},
      {:branch_deleted, "branch_deleted", :int, :opt},
      {:branch_files, "branch_files", :int, :opt},
      {:blocked, "blocked", :int, :opt},
      {:overrides, "overrides", :int, :opt},
      {:bypasses, "bypasses", :int, :opt},
      {:rewrites, "rewrites", :int, :opt}
    ],
    Kinds.MergeAttested => [
      {:sha, "sha", :str, :req},
      {:resolved_by_hand, "resolved_by_hand", :bool, :req},
      {:parents_attested, "parents_attested", :bool, :req},
      {:attested, "attested", :bool, :req}
    ],
    Kinds.FlowAttested => [
      {:merges, "merges", {:list, {:struct, Kinds.MergeAttested}}, :skip_empty},
      {:remap, "remap", {:struct, Kinds.Remap}, :opt}
    ],
    Kinds.Flow => [
      {:op, "op",
       {:enum, :snake,
        [
          :init,
          :clone,
          :start,
          :finish,
          :rename,
          :delete,
          :track,
          :checkout,
          :publish,
          :update,
          :rebase,
          :integrate,
          :config,
          :worktree,
          :other
        ]}, :req},
      {:command, "command", :str, :req},
      {:exit_code, "exit_code", :int, :req},
      {:result, "result", {:enum, :snake, [:pass, :stopped, :error]}, :req},
      {:sha_before, "sha_before", :str, :opt},
      {:sha_after, "sha_after", :str, :opt},
      {:refs_changed, "refs_changed", {:list, {:struct, Kinds.RefMove}}, :skip_empty},
      {:finished, "finished", :bool, :opt},
      {:settings_changed, "settings_changed", {:list, :str}, :skip_empty},
      {:url, "url", :str, :opt},
      {:step, "step", :str, :opt},
      {:lifecycle, "lifecycle", {:struct, Kinds.Lifecycle}, :opt},
      {:attested, "attested", {:struct, Kinds.FlowAttested}, :opt},
      {:release, "release", {:struct, Kinds.Release}, :opt}
    ],
    Kinds.FileDetail => [
      {:path, "path", :str, :opt},
      {:added, "added", :int, :req},
      {:deleted, "deleted", :int, :req},
      {:lines_after, "lines_after", :int, :opt}
    ],
    Kinds.TestCoverage => [
      {:lines, "lines", :num, :opt},
      {:functions, "functions", :num, :opt},
      {:branches, "branches", :num, :opt}
    ],
    Kinds.Commit => [
      {:sha, "sha", :str, :opt},
      {:parent, "parent", :str, :opt},
      {:result, "result",
       {:enum, :snake, [:pass, :override, :blocked, :error, :bypass, :rewrite]}, :req},
      {:added, "added", :int, :req},
      {:deleted, "deleted", :int, :req},
      {:files, "files", :int, :req},
      {:files_detail, "files_detail", {:list, {:struct, Kinds.FileDetail}}, :skip_empty},
      {:step, "step", :str, :opt},
      {:excluded_added, "excluded_added", :int, :opt},
      {:excluded_deleted, "excluded_deleted", :int, :opt},
      {:excluded_files, "excluded_files", :int, :opt},
      {:rules_failed, "rules_failed", {:list, :str}, :skip_empty},
      {:override_msg, "override_msg", :str, :opt},
      {:max_lines, "max_lines", :int, :opt},
      {:max_files, "max_files", :int, :opt},
      {:coverage, "coverage", :num, :opt},
      {:threshold, "threshold", :num, :opt},
      {:coverages, "coverages", {:struct, Kinds.TestCoverage}, :opt},
      {:thresholds, "thresholds", {:struct, Kinds.TestCoverage}, :opt},
      {:tests_passed, "tests_passed", :bool, :opt},
      {:test_run_id, "test_run_id", :str, :opt},
      {:attested, "attested", :bool, :skip_false},
      {:notes_tip, "notes_tip", :str, :opt},
      {:detected_latency_s, "detected_latency_s", :int, :opt},
      {:reflog_op, "reflog_op", {:enum, :kebab, @reflog_ops}, :opt},
      {:rewritten_from, "rewritten_from", :str, :opt},
      {:merge, "merge", :bool, :skip_false},
      {:recovered, "recovered", :bool, :skip_false},
      {:via_event, "via_event", :str, :opt},
      {:exit_code, "exit_code", :int, :req},
      {:duration_ms, "duration_ms", :int, :req},
      {:message_source, "message_source", :str, :opt}
    ],
    Kinds.GateRule => [
      {:id, "id", :str, :req},
      {:outcome, "outcome", {:enum, :snake, [:pass, :fail, :overridden, :skipped]}, :req},
      {:measured, "measured", :num, :opt},
      {:limit, "limit", :num, :opt}
    ],
    Kinds.Gate => [
      {:context, "context", {:enum, :snake, @gate_contexts}, :req},
      {:result, "result", {:enum, :snake, [:pass, :override, :blocked]}, :req},
      {:override_msg, "override_msg", :str, :opt},
      {:rules, "rules", {:list, {:struct, Kinds.GateRule}}, :req}
    ],
    Kinds.TestCounts => [
      {:passed, "passed", :int, :req},
      {:failed, "failed", :int, :req},
      {:skipped, "skipped", :int, :req}
    ],
    Kinds.TestFingerprint => [
      {:recipe, "recipe", :str, :req},
      {:toolchain, "toolchain", :str, :req},
      {:env, "env", :str, :req},
      {:policy, "policy", :str, :req}
    ],
    Kinds.TestRun => [
      {:context, "context", {:enum, :snake, @gate_contexts}, :req},
      {:recipe, "recipe", :str, :req},
      {:check_recipe, "check_recipe", :str, :opt},
      {:check_exit_code, "check_exit_code", :int, :opt},
      {:index_tree, "index_tree", :str, :req},
      {:worktree_tree, "worktree_tree", :str, :req},
      {:fingerprint, "fingerprint", {:struct, Kinds.TestFingerprint}, :req},
      {:tests, "tests", {:struct, Kinds.TestCounts}, :opt},
      {:coverage, "coverage", {:struct, Kinds.TestCoverage}, :opt},
      {:flaky, "flaky", {:list, :str}, :skip_empty},
      {:failed_apps, "failed_apps", {:list, :str}, :skip_empty},
      {:exit_code, "exit_code", :int, :req},
      {:duration_ms, "duration_ms", :int, :req},
      {:report_source, "report_source", {:enum, :kebab, [:report_json, :last_line]}, :opt}
    ],
    Kinds.Finding => [
      {:class, "class",
       {:enum, :snake, [:bypass, :rewrite, :foreign, :discard, :deleted, :orphan]}, :req},
      {:name, "ref", :str, :req},
      {:sha, "sha", :str, :opt},
      {:reflog_op, "reflog_op", {:enum, :kebab, @reflog_ops}, :req},
      {:rewritten_from, "rewritten_from", :str, :opt},
      {:dropped, "dropped", :int, :opt},
      {:dropped_attested, "dropped_attested", :int, :opt},
      {:orphan_event_id, "orphan_event_id", :str, :opt},
      {:command, "command", :str, :opt},
      {:via_event, "via_event", :str, :opt}
    ],
    Kinds.Reconcile => [
      {:findings, "findings", {:list, {:struct, Kinds.Finding}}, :req},
      {:cursor_advanced, "cursor_advanced", :bool, :req},
      {:cursor_lost, "cursor_lost", {:list, :str}, :req},
      {:baseline, "baseline", :bool, :req},
      {:refs_scanned, "refs_scanned", :int, :req},
      {:duration_ms, "duration_ms", :int, :req}
    ],
    Kinds.Waka => [
      {:entity, "entity", :str, :req},
      {:type, "type", {:enum, :snake, [:file, :app, :url, :domain]}, :req},
      {:time, "time", :num, :req},
      {:category, "category",
       {:enum, :spaced, [:coding, :building, :debugging, :running_tests, :code_reviewing]}, :opt},
      {:project, "project", :str, :opt},
      {:branch, "branch", :str, :opt},
      {:language, "language", :str, :opt},
      {:is_write, "is_write", :bool, :opt},
      {:lines, "lines", :int, :opt},
      {:lineno, "lineno", :int, :opt},
      {:cursorpos, "cursorpos", :int, :opt},
      {:dependencies, "dependencies", {:list, :str}, :skip_empty},
      {:human_line_changes, "human_line_changes", :int, :opt},
      {:plugin, "plugin", :str, :req},
      {:vf, "vf", :any, :req}
    ]
  }

  @doc """
  The envelope as a JSON object. Optional fields that are not measured are omitted.

  The envelope's `kind` must equal the kind of its `data` tag, and the payload must be the
  struct for that kind. Otherwise the match fails, which is a programming error.
  """
  @spec to_json(t()) :: String.t()
  def to_json(%__MODULE__{kind: kind, data: {kind, payload}} = envelope) do
    envelope
    |> encode_fields(@envelope_fields)
    |> Map.put("data", encode_payload(kind, payload))
    |> JSON.encode!()
  end

  @doc """
  Reads an envelope from its JSON object text. Unknown fields are ignored.

  Errors are `{:error, {:invalid_json, reason}}`, `{:error, {:missing, wire}}` for a required
  field that is absent, and `{:error, {:invalid, wire}}` for a value of the wrong type or an
  unknown enum value. An unknown kind is read as `{:unknown, name}`, with its payload kept as a
  map, so it writes back unchanged.
  """
  @spec from_json(String.t()) :: {:ok, t()} | {:error, term()}
  def from_json(json) when is_binary(json) do
    with {:ok, object} <- decode_object(json),
         {:ok, fields} <- decode_fields(object, @envelope_fields),
         {:ok, payload} <- decode_payload(fields.kind, Map.get(object, "data")) do
      {:ok, struct!(__MODULE__, Map.put(fields, :data, {fields.kind, payload}))}
    end
  end

  # Encoding

  defp encode_fields(struct, specs) do
    specs
    |> Enum.filter(fn {field, _wire, _type, rule} ->
      include?(rule, Map.fetch!(struct, field))
    end)
    |> Map.new(fn {field, wire, type, _rule} ->
      {wire, encode_value(type, Map.fetch!(struct, field))}
    end)
  end

  defp include?(:req, _value), do: true
  defp include?(:opt, value), do: not is_nil(value)
  defp include?(:skip_empty, value), do: value != []
  defp include?(:skip_false, value), do: value != false
  defp include?(:skip_zero, value), do: value != 0

  defp encode_value(_type, nil), do: nil
  defp encode_value(:datetime, datetime), do: format_timestamp(datetime)
  defp encode_value(:repo, id), do: %{"id" => id}
  defp encode_value(:backend, backend), do: %{"git" => wire(backend, :snake)}
  defp encode_value(:kind, {:unknown, name}), do: name
  defp encode_value(:kind, kind), do: wire(kind, :snake)
  defp encode_value({:enum, mode, _atoms}, atom), do: wire(atom, mode)

  defp encode_value({:struct, module}, struct),
    do: encode_fields(struct, Map.fetch!(@wire_fields, module))

  defp encode_value({:list, type}, items), do: Enum.map(items, &encode_value(type, &1))
  defp encode_value(_scalar, value), do: value

  defp encode_payload(:debug, %Kinds.Debug{fields: fields}), do: fields
  defp encode_payload({:unknown, _name}, payload), do: payload

  defp encode_payload(kind, payload) do
    %{__struct__: module} = payload
    ^module = Map.fetch!(@payloads, kind)
    encode_fields(payload, Map.fetch!(@wire_fields, module))
  end

  # The wire form is UTC with exactly three fractional digits, such as 2026-11-23T10:14:03.512Z.
  defp format_timestamp(datetime) do
    utc = DateTime.shift_zone!(datetime, "Etc/UTC")
    {microseconds, _precision} = utc.microsecond
    DateTime.to_iso8601(%{utc | microsecond: {div(microseconds, 1000) * 1000, 3}})
  end

  defp wire(atom, :snake), do: Atom.to_string(atom)
  defp wire(atom, :kebab), do: atom |> Atom.to_string() |> String.replace("_", "-")
  defp wire(atom, :spaced), do: atom |> Atom.to_string() |> String.replace("_", " ")

  # Decoding

  defp decode_object(json) do
    case JSON.decode(json) do
      {:ok, %{} = object} -> {:ok, object}
      {:ok, _other} -> {:error, {:invalid, "envelope"}}
      {:error, reason} -> {:error, {:invalid_json, reason}}
    end
  end

  defp decode_payload(_kind, nil), do: {:error, {:missing, "data"}}
  defp decode_payload(:debug, object) when is_map(object), do: {:ok, %Kinds.Debug{fields: object}}

  defp decode_payload({:unknown, _name}, object) when is_map(object), do: {:ok, object}

  defp decode_payload(kind, object) when is_map(object) do
    module = Map.fetch!(@payloads, kind)

    with {:ok, fields} <- decode_fields(object, Map.fetch!(@wire_fields, module)) do
      {:ok, struct!(module, fields)}
    end
  end

  defp decode_payload(_kind, _other), do: {:error, {:invalid, "data"}}

  defp decode_fields(object, specs) do
    Enum.reduce_while(specs, {:ok, %{}}, fn {field, wire, type, rule}, {:ok, acc} ->
      case decode_field(object, wire, type, rule) do
        {:ok, value} -> {:cont, {:ok, Map.put(acc, field, value)}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp decode_field(object, wire, type, rule) do
    case Map.get(object, wire) do
      nil -> absent(wire, type, rule)
      raw -> decode_value(type, raw, wire)
    end
  end

  defp absent(wire, type, rule) do
    case default(type, rule) do
      nil when rule == :req -> {:error, {:missing, wire}}
      value -> {:ok, value}
    end
  end

  defp default({:list, _type}, _rule), do: []
  defp default(_type, :skip_false), do: false
  defp default(_type, :skip_zero), do: 0
  defp default(_type, _rule), do: nil

  defp decode_value(type, raw, wire) do
    case convert(type, raw) do
      {:ok, value} -> {:ok, value}
      :error -> {:error, {:invalid, wire}}
      {:error, _reason} = error -> error
    end
  end

  defp convert(:str, raw) when is_binary(raw), do: {:ok, raw}
  defp convert(:int, raw) when is_integer(raw), do: {:ok, raw}
  defp convert(:num, raw) when is_number(raw), do: {:ok, raw}
  defp convert(:bool, raw) when is_boolean(raw), do: {:ok, raw}
  defp convert(:any, raw), do: {:ok, raw}
  defp convert(:datetime, raw) when is_binary(raw), do: parse_timestamp(raw)
  defp convert(:repo, %{"id" => id}) when is_binary(id), do: {:ok, id}
  defp convert(:backend, %{"git" => git}), do: convert({:enum, :snake, @backends}, git)

  # A kind this build does not know is kept under its own name, so a newer writer's event
  # still reads and writes back unchanged.
  defp convert(:kind, raw) when is_binary(raw) do
    case Enum.find(@kinds, &(wire(&1, :snake) == raw)) do
      nil -> {:ok, {:unknown, raw}}
      kind -> {:ok, kind}
    end
  end

  defp convert({:enum, mode, atoms}, raw) when is_binary(raw) do
    case Enum.find(atoms, &(wire(&1, mode) == raw)) do
      nil -> :error
      atom -> {:ok, atom}
    end
  end

  defp convert({:struct, module}, raw) when is_map(raw) do
    with {:ok, fields} <- decode_fields(raw, Map.fetch!(@wire_fields, module)) do
      {:ok, struct!(module, fields)}
    end
  end

  defp convert({:list, type}, raw) when is_list(raw) do
    raw
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, acc} ->
      case convert(type, item) do
        {:ok, value} -> {:cont, {:ok, [value | acc]}}
        other -> {:halt, other}
      end
    end)
    |> reverse_items()
  end

  defp convert(_type, _raw), do: :error

  defp reverse_items({:ok, items}), do: {:ok, Enum.reverse(items)}
  defp reverse_items(other), do: other

  defp parse_timestamp(text) do
    case DateTime.from_iso8601(text) do
      {:ok, datetime, _offset} -> {:ok, datetime}
      {:error, _reason} -> :error
    end
  end
end
