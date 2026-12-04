# The static gates of CI, in CI's order. `vf test` runs vf-check, then vf-test.

# Recipes run under PowerShell on Windows and under sh elsewhere.
set windows-shell := ["powershell.exe", "-NoLogo", "-Command"]

# Markdown format check with dprint, Elixir format check, strict compile, credo, dialyzer and doctor.
vf-check:
    dprint check
    mix format --check-formatted
    mix compile --warnings-as-errors
    mix credo --strict
    mix dialyzer
    mix doctor

# The root test suite.
vf-test:
    MIX_ENV=test mix test

# The API documentation of every app, built into docs/sdk with an index page. Needs ex_doc on PATH.
sdk:
    MIX_ENV=dev mix compile
    elixir scripts/sdk.exs
