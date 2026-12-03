#!/bin/sh
# Builds the vf escript and prints the path of the binary. The escript is configured in
# apps/vf/mix.exs, so this runs `mix escript.build` in that app, from the root.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
(cd "$root/apps/vf" && mix escript.build >&2)
echo "$root/apps/vf/vf"
