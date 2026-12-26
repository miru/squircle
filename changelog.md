# Changelog

English | [日本語](changelog_ja.md)

A record of development. Newest entries first.

## 2026-12-26

- The macOS app has a settings window (Command-comma) for the whole app: the language of
  the app's texts (same as macOS, English or Japanese), light or dark, a colour theme
  (macOS colours, Paper, Ocean, Forest or Sakura), and the font, size and line spacing of
  conversations. Changes apply at once and are saved in the user's defaults. The existing
  screens are shown in the chosen language; messages written by the connection itself
  (such as "Connecting to …") are still English only. Not yet built or run on a Mac.
- The macOS app now lists the channels we are in and keeps a page for each channel and
  each private conversation; text is said on the page being read. The connection form has
  a field for a server password (needed for bouncers such as ZNC), which is hidden while
  typed and never stored or shown. Pages keep their latest 5000 lines. Text being typed
  stays with its page. The connection form keeps what was typed, apart from the password,
  when it comes back after a connection ends. The app has a single window.
- `squircle-ffi` reports joining and leaving channels, topic changes and changes of our
  own nickname.
- Added a first skeleton of the macOS app in `apps/macos`: a Swift package with a tested
  session module, a form to connect and a view to read and type. Added
  `scripts/build-apple-core.sh`, which builds the Rust core as an XCFramework for it.
- `squircle-client` now keeps track of the channels we are in: members, their ranks and
  topics, and our own nickname after registration. The new events are not exposed through
  `squircle-ffi` yet.
- Documentation: added an English README (`README.md`), moved the Japanese one to
  `README_ja.md`, and added this changelog and the hand-over records under `docs/ai/`.
- Documentation: recorded the verified steps for compiling the generated Swift bindings.
  Added `AGENTS.md` and `AGENTS-miru.md` to `.gitignore`. (#6)
- Added `squircle-ffi`: the API for native user interfaces, with Swift bindings generated
  by UniFFI. (#5)
- Added `squircle-engine`: runs a session over a connection, with a command handle and an
  event stream, and a `connect` example. (#4)
- Added `squircle-client`: registration, capability negotiation and SASL PLAIN, as a state
  machine without I/O. (#3)
- Added `squircle-net`: line framing, text encodings and TCP/TLS connections. (#2)
- Created the workspace and `squircle-proto`: message parsing and building, and case
  mapping. (#1)
