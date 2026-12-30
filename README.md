# Squircle

English | [日本語](README_ja.md)

A lightweight, fast IRC client. The macOS app is the first one; a Windows app is planned.

The current version is 0.2.0. It is released as source code only: there is no ready-made
app to download, so you build it on your own Mac as described below. Squircle is free
software under the [Apache License 2.0](LICENSE).

## Building the macOS app from source

You need:

- A Mac with macOS 14 or later. The app has been built and used on macOS 27.3 on Apple
  silicon; older versions of macOS and Intel Macs have not been tried.
- Xcode 26 or later, the full app and not only the Command Line Tools (tried with
  Xcode 27.3). Open Xcode once after installing it so that it finishes setting itself up.
- Rust 1.88 or later, installed with [rustup](https://rustup.rs/).

Then, in Terminal:

```sh
git clone https://github.com/miru/squircle.git
cd squircle
scripts/build-macos-app.sh
open target/Squircle.app
```

The script builds the Rust core and then the app, `target/Squircle.app`.
The first build downloads the Rust dependencies and takes several minutes. To keep the
app, drag it into your Applications folder.

Things to know about an app built this way:

- It is signed ad hoc, for the Mac that built it, and it is not notarised by Apple. It
  opens normally on that Mac. Copied to another Mac, macOS refuses to open it until its
  owner allows it under System Settings > Privacy & Security ("Open Anyway").
- It contains the license texts of the software it is built from, in
  `Contents/Resources`, and not the paths of the source files on your Mac.
- Passwords of servers are stored in the macOS keychain. Because every build has a
  different signature, macOS may ask again for permission to read them after you rebuild.
- Before a password is sent to a server that is set up without TLS, the app asks. It does
  not connect until you agree. It asks once for each server, and again after the server's
  address or port changes. A password you type, such as `/msg NickServ identify …`, is
  held back in the same way, each time. The app recognises only the usual ways of giving
  one, so do not rely on it: use TLS where the server has it.
- To update, run `git pull` and the script again.

## Commands in the input field

A line that starts with `/` is a command. Where a channel is left out, the channel you are
reading is meant.

| Command | What it does |
| --- | --- |
| `/me <action>` | Says it as an action |
| `/msg <name> <text>` | Sends it without opening a page |
| `/query <nickname> [text]` | Opens the conversation with that person |
| `/topic [#channel] [topic]` | Sets the topic; without one, asks what the topic is |
| `/part [#channel] [reason]` | Leaves the channel |
| `/kick [#channel] <nickname> [reason]` | Removes somebody from the channel |
| `/invite <nickname> [#channel]` | Invites somebody to the channel |
| `/notice <name> <text>` | Sends a NOTICE |
| `/away [reason]` | Says you are away; without a reason, says you are back |
| `/quit [reason]` | Leaves the server |
| `/quote <line>`, `/raw <line>` | Sends the line to the server exactly as typed |

Any other command (`/join`, `/nick`, `/mode`, `/whois` and so on) goes to the server as typed.
Start with `//` to say text that itself starts with `/`.

Text too long for one message is sent as up to five. Longer text is not sent, and stays in
the input field. When you send a lot at once, the messages after the first five go out one
every two seconds, so that the server does not throw you out.

### Links

Addresses in messages and topics that start with `http://` or `https://` can be clicked.
A link leads exactly where its text says; an address that could be mistaken for another one
is left as plain text. Nothing is loaded before you click.

### Keys that help with typing

- `↑` and `↓` bring back what you sent from the page before. It is forgotten when the app
  quits
- `Tab` finishes a nickname or a channel's name you have begun; press it again for the next
  one that fits

### Without typing commands

The commands in the table, and `/join`, `/nick`, `/mode` and `/whois`, can also be given from
menus. A dialog opens for those that need filling in.

- The button to the left of the input field has every command for the page
- The Server, Channel and Conversation menus in the menu bar
- Right-click somebody in the list of users to talk to them, send a message or a NOTICE, look
  them up, change their rank or remove them. Double-click opens the conversation
- Right-click a server, a channel or a conversation in the list on the left

## License

Copyright 2026 The Squircle Authors

Squircle is licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).

The app is built from open-source Rust crates under their own licenses (MIT, Apache-2.0,
BSD-3-Clause, ISC, MPL-2.0, Unicode-3.0 and CDLA-Permissive-2.0). `cargo deny check`
verifies on every change that no dependency has a license outside the list in `deny.toml`;
`cargo deny list` prints which crate uses which license.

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
| `squircle-client` | Registration, capability negotiation, SASL authentication, channel and member state. No I/O | Implemented |
| `squircle-engine` | Runs the state machine over a connection; accepts commands and reports events; notices a dead connection and connects again | Implemented |
| `squircle-store` | Storage for settings and logs | Planned |
| `squircle-ffi` | The API exposed to user interfaces; the boundary called from Swift and C# (bindings generated with UniFFI) | Implemented (use from Swift verified on macOS; who is in a channel is not exposed yet; C# not started) |

```
crates/       The Rust core (the crates in the table above)
apps/macos/   The macOS app, a Swift package (a first skeleton)
apps/         One app per OS (planned: apps/windows)
scripts/      Build helpers
```

The macOS app is split into modules in the same way, each depending only on the ones
above it:

| Module | Role |
| --- | --- |
| `SquircleCoreFFI` | The Rust core as a static library (an XCFramework). Generated |
| `SquircleCore` | The Swift side of the core's API. Generated by UniFFI |
| `SquircleServers` | The servers the user saved, their file, and keeping passwords in the keychain: no views, tested except for the keychain itself |
| `SquircleSession` | What one connection shows and accepts: no views, fully tested |
| `SquircleWorkspace` | The saved servers with a connection for each, so that several can be connected at once, and what was said lately on all of them: no views, fully tested |
| `SquircleSettings` | App-wide settings (language, light or dark, colour theme, chat font), the app's texts in English and Japanese, and saving the settings: no views, fully tested |
| `SquircleUI` | The views |
| `Squircle` | The app's entry point |

## Development

You need Rust 1.88 or later and a C compiler (used to build the TLS cryptography library).
The checks also need [cargo-audit](https://crates.io/crates/cargo-audit) and
[cargo-deny](https://crates.io/crates/cargo-deny); install them once with
`cargo install --locked cargo-audit cargo-deny`.

Development happens on the `develop` branch: start a working branch from `develop` and
open the pull request against `develop`. The `main` branch is for releases only and
receives what is on `develop` when a release is made. Nobody commits to either branch
directly.

Before opening a pull request, run the checks on your own machine and write the result
into the pull request. One script runs them all: formatting, lints, tests, generating
the Swift bindings, and auditing the dependencies. It works on Linux and macOS.

The audit runs `cargo audit` and `cargo deny check`. They fail when a crate in `Cargo.lock`
has a known vulnerability, when a dependency has a license that `deny.toml` does not list,
or when a crate comes from anywhere but crates.io. Both fetch the advisory database, so
this step needs network access. When it fails, fix the cause (usually by updating the
crate); an exception goes into `deny.toml` with its reason, and only after the user agrees.

```sh
scripts/check.sh
```

GitHub Actions runs the same script for every pull request and for every push to
`develop` and `main` (`.github/workflows/ci.yml`). The script does not build or test the
macOS app, and neither does the workflow; do that on a Mac as described below.

The single steps, if you want only one of them:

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

### The macOS app

The app needs Xcode. Build the core first, then the app. The script produces the
XCFramework and the Swift bindings inside `apps/macos`; run it again whenever
`crates/squircle-ffi` changes.

```sh
scripts/build-apple-core.sh
cd apps/macos
swift build
swift test
swift run Squircle
```

To get an app with its icon, which you can keep in the Dock, build the bundle instead of
using `swift run`. This needs Xcode 26 or later; the bundle is signed for this Mac only.
The script builds the core again first, so it is enough by itself after a `git pull`.

```sh
scripts/build-macos-app.sh
open target/Squircle.app
```

Notifications of messages that arrive while the app is in the background, and of
keywords, need this bundle: macOS ties them to an app bundle, and the app started with
`swift run` does not send any. The first time, macOS asks whether to allow them. Keywords
are added in the settings (Command-comma), under General. When somebody else says
something that contains one of them, the app shows a notification and plays a sound, also
while it is the frontmost app.

The bundled app keeps its settings (language, colours, font) apart from the ones of
`swift run`, so they start from the defaults once. Saved servers and passwords are shared.
The icon is the Icon Composer file `apps/macos/Icon/AppIcon.icon`. The user built the
bundle and saw the icon in the Dock on macOS 27.3 with Xcode 27.3 (2026-12-26).

The oldest macOS the app runs on is 14. The same value is passed to the Rust build
(`MACOSX_DEPLOYMENT_TARGET`); without it the linker warns about every C object in the core.

#### Packing the app to give it to others

```sh
scripts/package-macos-app.sh
```

This builds the bundle and writes `target/Squircle-<version>-macos-<arm64 or x86_64>.zip`,
the file for a release on GitHub. Uploading it is done by hand.

- The licenses of most of the Rust crates in the app ask that their text comes along with
  the program. `scripts/third-party-notices.sh` copies the license files of every crate
  that is linked in, each one whole, into `Contents/Resources/THIRD-PARTY-NOTICES.txt`,
  beside Squircle's own `LICENSE` and the licenses of the Rust standard library. The
  UniFFI crates (MPL-2.0) come without a license file; their text is kept in
  `scripts/licenses`. The list also says where the source of each crate is.
- A compiler writes the paths of the source files into the program. They contain the name
  of the home folder. The build replaces them (`--remap-path-prefix` for Rust,
  `-file-prefix-map` for Swift) and removes the linker's list of object files.
  `scripts/check-macos-app-paths.sh` searches the finished bundle for the paths of the
  home folder, of the sources and of Rust's folders. The build warns when it finds one;
  packing stops.
- The app is built for the kind of Mac that packs it, Apple silicon or Intel, not both.
- The user ran the script on a Mac with Apple silicon (2026-12-31): it packed the app, and
  no path of that Mac was in the bundle or the zip file. While linking, Swift's build
  prints warnings about `.pcm` files it cannot find under `/squircle/…`: they come from
  the replaced paths, concern only debugging information that is not put into the app,
  and the build completes.

### Trying the core by hand

To try the core against a real server, use the bundled example. It prints what it
receives, and every line typed on standard input is sent as a raw IRC command.

```sh
cargo run -p squircle-engine --example connect -- irc.libera.chat <nickname> '#channel'
```

## Records

- Development record: [changelog.md](changelog.md)
- Current state and design decisions (in Japanese): [docs/ai/STATE.md](docs/ai/STATE.md),
  [docs/ai/DECISIONS.md](docs/ai/DECISIONS.md)
