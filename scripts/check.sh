#!/bin/sh
# Runs the checks every change to the Rust core must pass: formatting, lints,
# tests, and generating the Swift bindings. The project uses no hosted CI
# service, so whoever makes a change runs this on their own machine before
# opening a pull request and writes the result into the pull request.
#
# Works on Linux and macOS. It does not build or test the macOS app; for that
# see "The macOS app" in the README.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
target_dir=${CARGO_TARGET_DIR:-"$root/target"}

case "$(uname -s)" in
    Darwin) lib=libsquircle_ffi.dylib ;;
    *) lib=libsquircle_ffi.so ;;
esac

step() {
    printf '\n==> %s\n' "$1"
}

cd "$root"

step "Format"
cargo fmt --all --check

step "Lint"
cargo clippy --workspace --all-targets --locked -- -D warnings

step "Test"
cargo test --workspace --locked

step "Generate Swift bindings"
out="$target_dir/bindings/swift"
cargo build -p squircle-ffi --locked
rm -rf "$out"
cargo run -p squircle-ffi --features bindgen --bin uniffi-bindgen --locked -- \
    generate --language swift --no-format --out-dir "$out" \
    "$target_dir/debug/$lib"
test -s "$out/SquircleCore.swift"

printf '\nAll checks passed.\n'
