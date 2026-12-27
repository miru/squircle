#!/bin/sh
# Runs the checks every change to the Rust core must pass: formatting, lints,
# tests, generating the Swift bindings, and auditing the dependencies (known
# vulnerabilities, licenses, sources). Whoever makes a change runs this on
# their own machine before opening a pull request and writes the result into
# the pull request; GitHub Actions runs it again for the pull request.
#
# Works on Linux and macOS. It does not build or test the macOS app; for that
# see "The macOS app" in the README.
#
# The dependency audit needs cargo-audit and cargo-deny, and network access to
# fetch the advisory database. Install the two tools once with:
#
#   cargo install --locked cargo-audit cargo-deny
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

# Fail before the long steps when a tool for the last step is missing.
for tool in audit deny; do
    if ! cargo "$tool" --version >/dev/null 2>&1; then
        printf 'cargo-%s is not installed. Install it with:\n' "$tool" >&2
        printf '  cargo install --locked cargo-audit cargo-deny\n' >&2
        exit 1
    fi
done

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

step "Audit dependencies: known vulnerabilities"
cargo audit

step "Audit dependencies: vulnerabilities, licenses, sources"
cargo deny --locked check

printf '\nAll checks passed.\n'
