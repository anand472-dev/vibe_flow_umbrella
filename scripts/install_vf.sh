#!/bin/sh
# Builds vf and copies the binary to a directory: the one given as the first argument, or else
# the directory of the vf command on PATH now, or else ~/.local/bin when no vf is on PATH.
# An older vf in that directory is replaced.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
if [ $# -ge 1 ]; then
  dest=$1
elif current=$(command -v vf 2>/dev/null) && [ -n "$current" ]; then
  dest=$(dirname "$current")
else
  dest="$HOME/.local/bin"
fi
binary=$("$root/scripts/build_vf.sh")
mkdir -p "$dest"
install -m 755 "$binary" "$dest/vf"
echo "installed $dest/vf"
