#!/bin/sh
# Looks through a built app bundle for paths of the machine that built it:
# the home folder, the folder of these sources, and where Rust keeps its
# files. They contain the name of the person who built it and must not be in
# a file that is given to others. Exits with 1 when one is found.
#
# Usage: scripts/check-macos-app-paths.sh <bundle>
set -eu

if [ $# -ne 1 ] || [ ! -d "$1" ]; then
    echo "Usage: $0 <bundle>" >&2
    exit 2
fi

bundle=$1
root=$(cd "$(dirname "$0")/.." && pwd)
found=0

for path in "$HOME" "$root" "${CARGO_HOME:-$HOME/.cargo}" "${RUSTUP_HOME:-$HOME/.rustup}"; do
    # A path as short as "/" would match everything and tell nothing.
    if [ "${#path}" -lt 4 ]; then
        continue
    fi
    files=$(grep -r -l -a -F -e "$path" "$bundle" || true)
    if [ -n "$files" ]; then
        found=1
        echo "A path of this machine ($path) is inside:" >&2
        echo "$files" | sed 's/^/  /' >&2
    fi
done

if [ "$found" -ne 0 ]; then
    exit 1
fi
echo "No path of this machine is inside $(basename "$bundle")."
