# Documentation gate (ADR-E09): every module has a @moduledoc, and every public
# function has a @doc. Written by hand, because `mix doctor.gen.config` fails on
# Elixir 1.20 with doctor 0.23.0.
%Doctor.Config{
  umbrella: true,
  ignore_modules: [],
  ignore_paths: [],
  min_module_doc_coverage: 100,
  min_overall_doc_coverage: 100,
  min_overall_moduledoc_coverage: 100,
  min_module_spec_coverage: 0,
  min_overall_spec_coverage: 0,
  struct_type_spec_required: true,
  exception_moduledoc_required: true,
  raise: false,
  reporter: Doctor.Reporters.Full
}
