# The static gates of CI, in CI's order. `vf test` runs vf-check, then vf-test.

# Format check, strict compile, credo, dialyzer and doctor.
vf-check:
    mix format --check-formatted
    mix compile --warnings-as-errors
    mix credo --strict
    mix dialyzer
    mix doctor

# The root test suite.
vf-test:
    MIX_ENV=test mix test
