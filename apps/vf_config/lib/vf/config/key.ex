defmodule Vf.Config.Key do
  @moduledoc """
  The key table (design §11): the name, value type, default and validation of
  every policy key. This module is the only source of static defaults.

  A spec is a map with `:name`, `:type`, `:default` and `:nullable`. The default
  is a raw JSON-style value, and `nil` means unset. A key is nullable exactly when
  its default is unset. `validate/2` turns a raw value into a tagged value:

    * `{:bool, boolean}`
    * `{:int, non_neg_integer}`
    * `{:percent, float}`
    * `{:str, String.t()}`
    * `{:list, [String.t()]}`
    * `nil`, for a key that is unset

  Flow keys are described by `Vf.Config.Flow`. The per-command keys
  `git.backend.<command>` and `forge.transport.<command>` are described here.
  """

  alias Vf.Config.Flow

  @type value ::
          {:bool, boolean()}
          | {:int, non_neg_integer()}
          | {:percent, float()}
          | {:str, String.t()}
          | {:list, [String.t()]}
          | nil

  @type type ::
          :bool
          | {:int, 0 | 1}
          | :percent
          | :str
          | {:enum, [String.t()]}
          | :regex
          | {:match, String.t()}
          | :branch_ref
          | :list_str
          | :list_regex

  @type spec :: %{name: String.t(), type: type(), default: term(), nullable: boolean()}

  @known_agents ["agy", "copilot", "codex", "cursor", "claude"]
  @git_backends ["wrapper", "cli"]
  @transports ["cli", "api", "wrapper"]
  # These commands always use the api transport, so no forge.transport key may name them.
  @api_commands ["publish", "integrate"]

  @static [
    {"branches.linear", :bool, true},
    {"branches.name_pattern", :regex, "^[a-z0-9]+(-[a-z0-9]+)*$"},
    {"branches.version_pattern", :regex, "^v?[0-9]+\\.[0-9]+\\.[0-9]+$"},
    {"commit.max_lines", {:int, 0}, 3000},
    {"commit.max_file_lines", {:int, 0}, 1000},
    {"commit.max_files", {:int, 0}, 10},
    {"commit.size_exclude", :list_regex, ["\\.md$", "\\.txt$", "\\.json$", "\\.toml$"]},
    {"commit.message.agent", {:enum, @known_agents}, nil},
    {"commit.message.assume_consent", :bool, false},
    {"commit.message.style", {:enum, ["conventional", "plain"]}, "plain"},
    {"commit.message.subject_max", {:int, 1}, 72},
    {"commit.message.allow_coauthor", :bool, false},
    {"commit.message.timeout_secs", {:int, 1}, 60},
    {"compliance.mode", {:enum, ["strict", "audit"]}, "audit"},
    {"coverage.lines", :percent, 99},
    {"coverage.functions", :percent, 0},
    {"coverage.branches", :percent, 0},
    {"just.check_recipe", :str, "vf-check"},
    {"just.test_recipe", :str, "vf-test"},
    {"just.commit_recipe", :str, nil},
    {"just.release_recipe", :str, "vf-release"},
    {"just.build_recipe", :str, "vf-build"},
    {"just.publish_recipe", :str, "publish"},
    {"test.env_fingerprint", :list_str, []},
    {"release.type", {:enum, ["npm", "hex", "forge"]}, nil},
    {"git.backend", {:enum, @git_backends}, "wrapper"},
    {"privacy.identity", {:enum, ["hashed"]}, "hashed"},
    {"privacy.send_branch_names", :bool, true},
    {"privacy.send_file_paths", :str, "relative"},
    {"waka.enabled", :bool, false},
    {"forge.flavour", {:enum, ["forgejo", "github", "gitlab", "gitea"]}, nil},
    {"forge.transport", {:enum, @transports}, "wrapper"},
    {"forge.token_env", {:match, "^[A-Za-z_][A-Za-z0-9_]*$"}, "VF_FORGE_TOKEN"}
  ]

  @specs Map.new(@static, fn {name, type, default} ->
           {name, %{name: name, type: type, default: default, nullable: is_nil(default)}}
         end)

  @doc """
  Returns the spec of a policy key. It covers the static keys, the per-command keys
  `git.backend.<command>` and `forge.transport.<command>`, and the flow keys.
  Returns `:error` for a name that is not a policy key.
  """
  @spec lookup(String.t()) :: {:ok, spec()} | :error
  def lookup(name) do
    case Map.fetch(@specs, name) do
      {:ok, spec} -> {:ok, spec}
      :error -> lookup_dynamic(name)
    end
  end

  defp lookup_dynamic("git.backend." <> command),
    do: command_spec("git.backend", command, @git_backends)

  defp lookup_dynamic("forge.transport." <> command) when command not in @api_commands,
    do: command_spec("forge.transport", command, @transports)

  defp lookup_dynamic("flow." <> rest), do: Flow.spec(rest)
  defp lookup_dynamic(_name), do: :error

  defp command_spec(prefix, command, options) do
    if Regex.match?(~r/^[a-z][a-z0-9-]*$/, command) do
      {:ok, %{name: prefix <> "." <> command, type: {:enum, options}, default: nil, nullable: true}}
    else
      :error
    end
  end

  @doc "Returns every static key with its raw default, in table order."
  @spec static_defaults() :: [{String.t(), term()}]
  def static_defaults, do: Enum.map(@static, fn {name, _type, default} -> {name, default} end)

  @doc """
  Returns true for a `forge.transport.<command>` name that no setting may use, because
  `publish` and `integrate` always use the api transport. `lookup/1` does not know these names.
  """
  @spec api_only?(String.t()) :: boolean()
  def api_only?("forge.transport." <> command), do: command in @api_commands
  def api_only?(_name), do: false

  @doc "Returns the commit-message agents this build knows (design §11.1)."
  @spec known_agents() :: [String.t()]
  def known_agents, do: @known_agents

  @doc """
  Validates a raw JSON-style value against a spec and returns its tagged value.
  A `null` is valid only for a nullable spec.
  """
  @spec validate(spec(), term()) :: {:ok, value()} | {:error, String.t()}
  def validate(%{nullable: true}, nil), do: {:ok, nil}
  def validate(%{nullable: false}, nil), do: {:error, "must not be null"}

  def validate(%{type: type}, raw) do
    if valid?(type, raw),
      do: {:ok, tag(type, raw)},
      else: {:error, expected(type)}
  end

  @doc """
  Converts the text of an environment variable, `.env` entry or git config value to
  a raw JSON-style value for the spec. An empty text is unset for a nullable key.
  """
  @spec from_string(spec(), String.t()) :: {:ok, term()} | {:error, String.t()}
  def from_string(%{nullable: true}, ""), do: {:ok, nil}
  def from_string(%{type: type}, text), do: parse_text(type, text)

  defp valid?(:bool, raw), do: is_boolean(raw)
  defp valid?({:int, min}, raw), do: is_integer(raw) and raw >= min
  defp valid?(:percent, raw), do: is_number(raw) and raw >= 0 and raw <= 100
  defp valid?(:str, raw), do: is_binary(raw)
  defp valid?({:enum, options}, raw), do: is_binary(raw) and raw in options
  defp valid?(:regex, raw), do: is_binary(raw) and compiles?(raw)
  defp valid?({:match, pattern}, raw), do: is_binary(raw) and Regex.match?(Regex.compile!(pattern), raw)
  defp valid?(:branch_ref, raw), do: is_binary(raw) and branch_ref?(raw)
  defp valid?(:list_str, raw), do: is_list(raw) and Enum.all?(raw, &is_binary/1)
  defp valid?(:list_regex, raw), do: is_list(raw) and Enum.all?(raw, &pattern?/1)

  defp branch_ref?(raw) do
    raw in ["master", "dev"] or
      Regex.match?(~r/^(release|support)\/v(0|[1-9][0-9]*)([.](0|[1-9][0-9]*))?$/, raw)
  end

  # A `!` prefix re-includes a file (design §11); the rest must be a regular expression.
  defp pattern?("!" <> rest), do: compiles?(rest)
  defp pattern?(pattern) when is_binary(pattern), do: compiles?(pattern)
  defp pattern?(_other), do: false

  defp compiles?(pattern), do: match?({:ok, _regex}, Regex.compile(pattern))

  defp tag(:bool, raw), do: {:bool, raw}
  defp tag({:int, _min}, raw), do: {:int, raw}
  defp tag(:percent, raw), do: {:percent, raw * 1.0}
  defp tag(type, raw) when type in [:list_str, :list_regex], do: {:list, raw}
  defp tag(_text_type, raw), do: {:str, raw}

  defp expected(:bool), do: "expected true or false"
  defp expected({:int, 0}), do: "expected a whole number of 0 or more"
  defp expected({:int, 1}), do: "expected a whole number of 1 or more"
  defp expected(:percent), do: "expected a number from 0 to 100"
  defp expected(:str), do: "expected a string"
  defp expected({:enum, options}), do: "expected one of: " <> Enum.join(options, ", ")
  defp expected(:regex), do: "expected a valid regular expression"
  defp expected({:match, pattern}), do: "expected a value matching " <> pattern
  defp expected(:branch_ref), do: "expected master, dev, release/<version> or support/<version>"
  defp expected(:list_str), do: "expected a list of strings"
  defp expected(:list_regex), do: "expected a list of valid regular expressions"

  defp parse_text(:bool, "true"), do: {:ok, true}
  defp parse_text(:bool, "false"), do: {:ok, false}
  defp parse_text(:bool, _text), do: {:error, "expected true or false"}

  defp parse_text({:int, _min}, text) do
    case Integer.parse(text) do
      {number, ""} -> {:ok, number}
      _other -> {:error, "expected a whole number"}
    end
  end

  defp parse_text(:percent, text) do
    case Float.parse(text) do
      {number, ""} -> {:ok, number}
      _other -> {:error, "expected a number from 0 to 100"}
    end
  end

  defp parse_text(type, text) when type in [:list_str, :list_regex] do
    case JSON.decode(text) do
      {:ok, list} -> {:ok, list}
      {:error, _reason} -> {:error, "expected a JSON array, such as [\"a\", \"b\"]"}
    end
  end

  defp parse_text(_text_type, text), do: {:ok, text}
end
