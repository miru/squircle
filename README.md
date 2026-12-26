# Squircle

English | [日本語](README_ja.md)

A lightweight, fast IRC client for macOS and Windows.

## Architecture

Shared logic lives in a Rust core, and each OS gets its own native user interface:
SwiftUI/AppKit on macOS, and WinUI 3 is planned for Windows.

The core is split into one crate per feature. Dependencies run in one direction only,
from the top of the table to the bottom: a crate higher up knows nothing about the crates
below it. Replacing one part therefore does not ripple into the others.

| Crate | Role | Status |
| --- | --- | --- |
| `squircle-proto` | Parsing and building messages, case mapping of names. No I/O, no dependencies | Implemented |
| `squircle-net` | Line framing, text encoding conversion (including ISO-2022-JP), TCP/TLS connections | Implemented |
| `squircle-client` | Registration, capability negotiation, SASL authentication, channel and member state, reconnection policy. No I/O | Partly implemented (registration, capability negotiation, SASL authentication, channel and member state; no reconnection policy yet) |
| `squircle-engine` | Runs the state machine over a connection; accepts commands and reports events | Implemented |
| `squircle-store` | Storage for settings and logs | Planned |
| `squircle-ffi` | The API exposed to user interfaces; the boundary called from Swift and C# (bindings generated with UniFFI) | Implemented (use from Swift verified on macOS; C# not started) |

```
crates/   The Rust core (the crates in the table above)
apps/     One app per OS (planned: apps/macos, apps/windows)
```

## Development

You need Rust 1.85 or later and a C compiler (used to build the TLS cryptography library).

```sh
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings
cargo fmt --all --check
```

Generate the Swift bindings (the `SquircleCore` module) as follows. On macOS the library
has the `.dylib` extension. The generator runs `cargo metadata`, so the dependency crates
must already be downloaded.

```sh
cargo build -p squircle-ffi
cargo run -p squircle-ffi --features bindgen --bin uniffi-bindgen -- \
    generate --language swift --no-format --out-dir target/bindings/swift \
    target/debug/libsquircle_ffi.dylib
```

This produces three files: `SquircleCore.swift`, `SquircleCoreFFI.h` and
`SquircleCoreFFI.modulemap`. A Swift program can be compiled against them like this:

```sh
swiftc -I target/bindings/swift \
    -Xcc -fmodule-map-file=target/bindings/swift/SquircleCoreFFI.modulemap \
    target/bindings/swift/SquircleCore.swift main.swift \
    target/debug/libsquircle_ffi.a \
    -o example
```

- Pass the static library (`.a`) by its path. With `-L target/debug -lsquircle_ffi` the
  linker picks the `.dylib` that sits in the same directory instead.
- No extra frameworks or libraries need to be named.
- `onEvent(event:)` of `IrcConnectionListener` is called on a thread owned by the core.
  Switch to the main thread before updating the user interface.

These steps were verified with macOS 27.3 (arm64), Swift 6.4.4 and Rust 1.100.1
(2026-12-26). A Swift program opened a connection, sent one line and disconnected against
a local stand-in server, and compilation produced no warnings. Use from an Xcode project
and a connection to a real IRC server have not been verified yet.

To try the core against a real server, use the bundled example. It prints what it
receives, and every line typed on standard input is sent as a raw IRC command.

```sh
cargo run -p squircle-engine --example connect -- irc.libera.chat <nickname> '#channel'
```

## Records

- Development record: [changelog.md](changelog.md)
- Current state and design decisions (in Japanese): [docs/ai/STATE.md](docs/ai/STATE.md),
  [docs/ai/DECISIONS.md](docs/ai/DECISIONS.md)
