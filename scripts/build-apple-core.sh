#!/bin/sh
# Builds the Rust core for the macOS app and puts the results where the
# Swift package in apps/macos expects them:
#
#   apps/macos/Frameworks/SquircleCoreFFI.xcframework   the static library
#   apps/macos/Sources/SquircleCore/SquircleCore.swift  the Swift bindings
#
# Both are generated and are not kept in the repository. Run this again
# whenever crates/squircle-ffi changes. It needs Xcode and Rust.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
app="$root/apps/macos"
target_dir=${CARGO_TARGET_DIR:-"$root/target"}
work="$target_dir/apple-core"

# The oldest macOS the app runs on. This must match `platforms` in
# apps/macos/Package.swift, or the linker warns about every C object.
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"

# Rust writes the full path of each source file into the program, for its
# error messages. Those paths contain the name of the home folder and where
# this copy of the sources is kept, which is nobody else's business once the
# app is handed on. Replace them with short made-up ones. Later flags win,
# so the home folder as a whole comes first. The separator is the one
# CARGO_ENCODED_RUSTFLAGS asks for; it lets the paths contain spaces.
sep=$(printf '\037')
flags=${CARGO_ENCODED_RUSTFLAGS:-}
if [ -z "$flags" ] && [ -n "${RUSTFLAGS:-}" ]; then
    flags=$(printf '%s' "$RUSTFLAGS" | tr -s ' ' "$sep")
fi
for map in \
    "$HOME=/home" \
    "${RUSTUP_HOME:-$HOME/.rustup}=/rustup" \
    "${CARGO_HOME:-$HOME/.cargo}=/cargo" \
    "$root=/squircle"; do
    flags="${flags:+$flags$sep}--remap-path-prefix=$map"
done
export CARGO_ENCODED_RUSTFLAGS="$flags"

cd "$root"
cargo build -p squircle-ffi --release --locked

rm -rf "$work"
mkdir -p "$work/bindings" "$work/headers"
cargo run -p squircle-ffi --features bindgen --bin uniffi-bindgen --locked -- \
    generate --language swift --no-format --out-dir "$work/bindings" \
    "$target_dir/release/libsquircle_ffi.dylib"

# An XCFramework wants the module map under this exact name.
cp "$work/bindings/SquircleCoreFFI.h" "$work/headers/SquircleCoreFFI.h"
cp "$work/bindings/SquircleCoreFFI.modulemap" "$work/headers/module.modulemap"

rm -rf "$app/Frameworks/SquircleCoreFFI.xcframework"
mkdir -p "$app/Frameworks" "$app/Sources/SquircleCore"
xcodebuild -create-xcframework \
    -library "$target_dir/release/libsquircle_ffi.a" \
    -headers "$work/headers" \
    -output "$app/Frameworks/SquircleCoreFFI.xcframework"
cp "$work/bindings/SquircleCore.swift" "$app/Sources/SquircleCore/SquircleCore.swift"

echo "The core is ready."
