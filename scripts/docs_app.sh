#!/bin/sh
# Generates the HTML docs of one umbrella app with the ex_doc executable (ADR-E09).
# `mix docs` runs it inside each app directory (apps/<app>) through `mix cmd`.
# The output goes to the root doc/ directory, which .gitignore already excludes.
set -eu

app=$(basename "$PWD")
env_name=${MIX_ENV:-test}
version=$(sed -n 's/^ *version: "\([^"]*\)".*/\1/p' mix.exs | head -n 1)
ebin="$PWD/../../_build/$env_name/lib/$app/ebin"
output="$PWD/../../doc/$app"

exec ex_doc "$app" "$version" "$ebin" --output "$output" --formatter html
