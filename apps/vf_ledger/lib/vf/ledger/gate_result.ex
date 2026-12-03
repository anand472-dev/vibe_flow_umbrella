defmodule Vf.Ledger.GateResult do
  @moduledoc """
  The gate outcome recorded in an attestation (C07). `result` is one of `:pass`, `:override`
  and `:blocked`. `size` holds the size facts (C09): `added`, `deleted`, `files` and `excluded`.
  """

  defstruct [
    :result,
    :override_msg,
    :coverage,
    :threshold,
    :tests_passed,
    :size,
    :fingerprint,
    rules_failed: []
  ]

  @type verdict :: :pass | :override | :blocked

  @type size :: %{
          added: non_neg_integer(),
          deleted: non_neg_integer(),
          files: non_neg_integer(),
          excluded: non_neg_integer()
        }

  @type t :: %__MODULE__{
          result: verdict(),
          rules_failed: [String.t()],
          override_msg: String.t() | nil,
          coverage: float() | nil,
          threshold: float() | nil,
          tests_passed: boolean() | nil,
          size: size() | nil,
          fingerprint: String.t() | nil
        }
end
