#!/bin/sh
# Writes the license texts of everything that is compiled into the macOS app,
# so that they can be put into the app bundle:
#
#   <out-dir>/THIRD-PARTY-NOTICES.txt                  the Rust crates
#   <out-dir>/RUST-STANDARD-LIBRARY-COPYRIGHT.html     the Rust standard library
#
# Most of the licenses ask that their text and the copyright lines come along
# with a program that contains the code. The license files are copied from the
# crates as they are, each one whole; a text that many crates share is written
# once. The crates are the ones Cargo.lock names for this machine's kind of
# Mac, without those used only for building or testing.
#
# Usage: scripts/third-party-notices.sh <out-dir>
#
# It needs Rust and the crates already downloaded, which a build does.
set -eu

if [ $# -ne 1 ]; then
    echo "Usage: $0 <out-dir>" >&2
    exit 2
fi

root=$(cd "$(dirname "$0")/.." && pwd)
out_dir=$1
out="$out_dir/THIRD-PARTY-NOTICES.txt"
cargo_home=${CARGO_HOME:-"$HOME/.cargo"}
host=$(rustc -vV | sed -n 's/^host: //p')

mkdir -p "$out_dir"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

cd "$root"
# One line for each crate: name, version, license, where its source is.
# Crates of this workspace have a path in brackets and are left out; their
# license is the LICENSE file.
cargo tree -p squircle-ffi --target "$host" -e normal --prefix none --locked \
    -f '{p}|{l}|{r}' |
    sed -e 's/ (\*)//' -e 's/ (proc-macro)//' |
    grep -v ' (/' |
    sort -u >"$tmp/crates"

rule="==============================================================================="

{
    echo "Squircle: licenses of the software it contains"
    echo "$rule"
    echo
    echo "Squircle itself is under the Apache License 2.0; see the file LICENSE"
    echo "beside this one. Its source code is at https://github.com/miru/squircle"
    echo
    echo "The app contains the Rust crates listed below and the Rust standard"
    echo "library. Each keeps its own license. The texts follow the list."
    echo
    echo "Crates under the Mozilla Public License 2.0 are used unchanged. Their"
    echo "source code is available at the address given for each crate, and at"
    echo "https://crates.io under the same name and version."
    echo
    echo "The Rust standard library (https://github.com/rust-lang/rust) is under"
    echo "the MIT license or the Apache License 2.0, and contains further"
    echo "libraries. Their licenses are in RUST-STANDARD-LIBRARY-COPYRIGHT.html"
    echo "beside this file, when the Rust installation that built the app"
    echo "provided it, and at https://github.com/rust-lang/rust in any case."
    echo
    echo "$rule"
    echo "Crates"
    echo "$rule"
    echo
    while IFS='|' read -r crate license repo; do
        echo "$crate"
        echo "    License: $license"
        echo "    Source:  ${repo:-https://crates.io}"
    done <"$tmp/crates"
    echo
} >"$out"

: >"$tmp/seen"
while IFS='|' read -r crate license repo; do
    name=${crate%% v*}
    version=${crate##* v}
    dir=
    for candidate in "$cargo_home"/registry/src/*/"$name-$version"; do
        if [ -d "$candidate" ]; then
            dir=$candidate
        fi
    done
    if [ -z "$dir" ]; then
        echo "The source of $crate is not under $cargo_home/registry. Build first." >&2
        exit 1
    fi

    found=0
    for file in "$dir"/*; do
        [ -f "$file" ] || continue
        base=$(basename "$file")
        case "$base" in
            LICEN[SC]E* | licen[sc]e* | COPYING* | COPYRIGHT* | UNLICEN[SC]E* | NOTICE* | PATENTS*) ;;
            *) continue ;;
        esac
        found=1
        sum=$(cksum <"$file")
        first=$(grep -F "$sum|" "$tmp/seen" | head -n 1 | cut -d'|' -f2-) || true
        {
            echo "$rule"
            echo "$crate: $base"
            echo "$rule"
            echo
            if [ -n "$first" ]; then
                echo "The same text as: $first"
            else
                cat "$file"
                echo "$sum|$crate: $base" >>"$tmp/seen"
            fi
            echo
        } >>"$out"
    done

    if [ "$found" -eq 0 ]; then
        # The crate comes without a license file. Use the text kept for its
        # license in scripts/licenses, or stop: guessing is not good enough.
        fallback="$root/scripts/licenses/$license.txt"
        if [ ! -f "$fallback" ]; then
            echo "$crate has no license file and there is none for \"$license\" in scripts/licenses." >&2
            exit 1
        fi
        {
            echo "$rule"
            echo "$crate: $license"
            echo "$rule"
            echo
            echo "The crate has no license file of its own. The text of its license is in"
            echo "the section \"$license\" at the end."
            echo
        } >>"$out"
        echo "$license" >>"$tmp/fallbacks"
    fi
done <"$tmp/crates"

if [ -f "$tmp/fallbacks" ]; then
    sort -u "$tmp/fallbacks" | while read -r license; do
        {
            echo "$rule"
            echo "$license"
            echo "$rule"
            echo
            cat "$root/scripts/licenses/$license.txt"
            echo
        } >>"$out"
    done
fi

# The licenses of the standard library, as the Rust installation has them.
std_notice="$(rustc --print sysroot)/share/doc/rust/COPYRIGHT-library.html"
rm -f "$out_dir/RUST-STANDARD-LIBRARY-COPYRIGHT.html"
if [ -f "$std_notice" ]; then
    cp "$std_notice" "$out_dir/RUST-STANDARD-LIBRARY-COPYRIGHT.html"
else
    echo "Note: this Rust installation has no $std_notice" >&2
fi

echo "Wrote $out ($(wc -l <"$tmp/crates" | tr -d ' ') crates)"
