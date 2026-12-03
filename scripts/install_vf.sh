#!/bin/sh
# Builds vf and copies the binary to a directory, by default ~/.local/bin, or to the directory
# given as the first argument. An older vf in that directory is replaced.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
dest=${1:-"$HOME/.local/bin"}
binary=$("$root/scripts/build_vf.sh")
mkdir -p "$dest"
install -m 755 "$binary" "$dest/vf"
echo "installed $dest/vf"
