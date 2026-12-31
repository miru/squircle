# Changelog

English | [日本語](changelog_ja.md)

A record of development. Newest entries first.

## After 0.2.0

- A channel's name is refused only for the characters the protocol keeps out of one
  (RFC 2812: NUL, BELL, CR, LF, space and comma). The check added with D57 also turned
  away names with a wide space or another unusual character, so that such a channel did
  not appear after joining it, and its members could not be given a rank from the app
  (D58).
- Hardened security across the Rust core and macOS app following a full code and license
  audit (D57):
  - Reject channel names containing whitespace or control characters on `JOIN` and validate
    the channel name in `RankChange.outgoing`, preventing `MODE` parameter injection from a
    malicious server.
  - Validate registration credentials and server password encoding/length before connecting,
    abort registration if sending `PASS` or `AUTHENTICATE` fails, redact `PASS` /
    `AUTHENTICATE` parameters from `SendFailed` events, reject NUL bytes in SASL PLAIN
    credentials, and zeroize password buffers on drop with `zeroize`.
  - Eliminated `O(N log N)` full-channel sorting on every member update (`O(1)` for
    removals, linear bucket ordering / single-pass lookup for additions) and quadratic loops
    in mode and tag parsing; bounded queued commands during connect (`held`) and pending
    rejoin channels.
  - Excluded `/msg` and password-like inputs (including rejected ones) from in-memory input
    history, queued multiple unencrypted typed-password prompts instead of overwriting,
    extended BiDi/control sanitization to channel/user names, notifications and IRCv3 hex
    colour codes, created `servers.json` directly with mode `0600` before atomic rename, set
    `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` on keychain items, and restricted
    `EarlierDefaults` migration to known Squircle keys.
- The app runs in the App Sandbox. macOS lets it reach its own folder
  (`~/Library/Containers/io.github.miru.Squircle`) and the network as a client, and
  nothing else of the user's files. On its first run in the sandbox the app copies the
  saved servers and the settings from where earlier versions kept them; the old files
  stay where they are, so an older version still works. The passwords stay in the same
  keychain; macOS may ask once more for permission to read them. The user built it on
  a Mac, tried it, and found no problem (D56).
- `scripts/build-macos-app.sh` signs the app with the Hardened Runtime. macOS then keeps
  other code from being loaded into the app and other programs from reading its memory
  (which holds the server passwords while it runs). The signature is still ad hoc. The
  App Sandbox is still not used; that is the user's decision to make (D55).
- The items left open by the security review before 0.1.0 were checked again against the
  code. Most had been dealt with since. Three were still there and are now fixed:
  - A received line is cut into its parts while it is still bytes, and each part is then
    read in its encoding by itself. Before, the whole line was turned into text first, so
    a part that was badly formed in the connection's encoding (ISO-2022-JP above all)
    could take the words after it with it. A line that mixes encodings, such as a UTF-8
    channel name with Shift_JIS words, now reads right in both.
  - The core remembers at most 512 capabilities and 512 server parameters. A server that
    keeps naming new ones can no longer make these lists grow without end.
  - The check on GitHub names the one outside action it uses by its commit, not by a tag
    that could be moved to other code.
- The app bundle now contains the license texts of the software it is built from, and the
  build keeps the paths of the source files (which contain the name of the home folder)
  out of the program. `scripts/package-macos-app.sh` packs the bundle into a zip file for
  a release and stops when a license text is missing or a path is still inside. This
  prepares for attaching a built app to releases; whether to do so is the user's
  decision. The user ran it on a Mac: the app was packed and no path was inside

## 0.2.0

What was recorded from 2026-12-30 on, down to the entry for 0.1.0. Released as source code
only, for macOS, like 0.1.0. Not tried yet with this version: real servers, most of the
screens by hand, and TLS with the new commands. Details are in `docs/ai/STATE.md`.

## 2026-12-31

- Addresses of web pages in messages and topics can be clicked. Only `http` and `https`
  become links, a link is always exactly the text that is shown, and what could be read as
  another address (`https://example.com@other.example`, letters of other scripts in the
  server's name) does not become one
- What you send is spaced the way RFC 1459 (8.10) describes, so that the server does not
  throw you out for sending too fast: five messages at once, then one every two seconds.
  Answers to the server's `PING` and leaving do not wait
- The channels of a server are joined with few lines instead of a line for each
- A password you type, such as `/msg NickServ identify …`, is held back on a connection
  without TLS until you agree (the user's instruction). The app recognises the usual ways of
  giving one to a network's services and to the server; it cannot recognise every password
- The up and down arrow keys bring back what was sent from the page before. A page keeps a
  hundred lines, and none of it is saved
- Tab finishes a nickname or a channel's name that was begun
- At most 250,000 members are recorded for all channels together, so that a malicious server
  cannot use up the memory
- There are at most ten notifications in ten seconds, counted apart for what is meant for
  you and what is not. The messages beyond that are on their pages all the same
- Tests give every command to a small IRC server on the same machine and check its answers
- The commands that start with `/` can be given without typing them (the user's instruction):
  from the button to the left of the input field, from the Server, Channel and Conversation
  menus in the menu bar, and by right-clicking in the list on the left and in the list of
  users. A dialog opens for those that need filling in. Double-clicking a user opens the
  conversation
- When the server refuses something, its answer is also shown on the page of the channel or
  person it is about, or else on the page being read. It used to be on the server's page only
- Two people whose names look the same but are written with different characters are no
  longer taken for one. One leaving took both off the list of users, and they shared one
  conversation page, so that words meant for one could go to the other
- A line that changes the rank of a great many people is handled faster
- Names are compared by the server's own rule (the user's instruction). As RFC 2812 has it,
  `[` and `{` and a few more are the same letter; when the server names another rule, that
  one holds. One person no longer ends up with two pages
- Text too long for one message is sent as several (the user's instruction), also with
  `/me`, `/msg` and `/query`. Lengths are counted in the encoding sent to the server, and no
  character is cut in two. Text that would take more than five is not sent at all and stays
  in the input field
- The implementation was compared with the IRC RFCs (1459, 2810 to 2813, 7194), read from
  the RFC Editor together with their errata (the user's instruction). Three things were
  put right; the whole comparison is in D42 of `docs/ai/DECISIONS.md` (in Japanese).
  - Text given to `/topic`, `/part`, `/kick`, `/quit`, `/away` and `/notice` reached the
    server as its first word only. These are now sent with the parameters RFC 2812 gives
    them, the text last. A channel that is left out is the one being read. `/invite` is
    read the same way. This is how other IRC clients work
  - `/quote` and `/raw` send a line exactly as typed
  - A line that starts with a prefix (the sender's name) is not sent (RFC 2812, 2.3), nor
    is one with more than 15 parameters (2.3.1)
- Over a connection without TLS (not encrypted), a password is not sent until the user
  agrees (the user's decision). Connecting brings up a question, and "Don't Connect"
  leaves the server unconnected. The agreement is saved with the server and not asked for
  again; it is asked again after the server's address or port changes. Connecting when the
  app starts asks as well. The core refuses settings that lack the mark of agreement.
- The members of a channel now go from the core to the app as changes, not as the whole
  list on every change (the user agreed to the change of API). The whole list is passed
  only when the server lists everyone. In a large channel, people coming and going no
  longer cost work and memory in proportion to its size. Nothing looks different on
  screen. When a change does not fit the list the app has, the app asks the server for the
  list again, once (`NAMES`).

## 2026-12-30

- When the app ends it now tells the servers it is connected to that it is leaving (QUIT).
  Before, the connections simply broke, which looks like a lost line to everybody else.
  Ending the app takes up to about 0.4 seconds longer for it.
- When the person of a conversation changes their nickname, the page of the conversation
  takes the new name. Before, the page kept the old name and what was said under the new
  one went to a second page. When the new name already has a page, both stay as they are.

- The core now also limits what a server can make it keep: at most 1,000 channels, and at
  most 25,000 members of one channel. What comes after is not recorded.
- The queues of events between the core and the screen are limited: 256 events in the
  core and 256 in the app. Beyond that the core stops reading from the server, which is
  made to wait until the screen has caught up. There was no limit before, so a server
  that kept sending faster than the screen could show made the memory grow without end.
  Nothing that arrives is dropped, and the order stays the same.

- The input field understands `/me`, `/msg` and `/query`. `/me waves` is sent as an action
  on the page being read. `/msg name text` sends the text to a person or a channel without
  showing it on any page and without making a page, because this is how passwords are
  given to a network's services. `/query name` opens the conversation with a person, and
  says what follows the name there. A command used the wrong way is answered with one
  line that says how it is used. Every other command is still sent to the server as typed.
- When somebody leaves the server (QUIT) or changes their nickname, the channels they are
  in and the conversation with them now say so. Neither was shown before.
- The control characters for colours, bold and other formatting are removed from every
  line of a page and from the topic. They used to be shown as they came. The formatting
  itself (colouring the text, making it bold) is not drawn yet.
- A notification sound is not played until 3 seconds after the one before; notifications
  in between are shown without it. A burst of private messages or mentions can no longer
  keep the sound playing.
- What comes from the network can make at most 500 pages on one connection. After that,
  words that would need a new page are shown on the server's page, so that messages under
  endless new names cannot make pages without end. Pages the user opens are not limited.

## 0.1.0

The first release: everything recorded below. It is released as source code only, for
macOS; see "Building the macOS app from source" in the [README](README.md). The app is
not signed with a Developer ID and not notarised.

## 2026-12-27

- The repository is public (the user published it), and GitHub Actions is back: it runs
  `scripts/check.sh` for every pull request and for every push to `develop` and `main`.
  `develop` went into `main` for the release with a merge commit.
- `scripts/build-macos-app.sh` now builds the Rust core itself before the app, by running
  `scripts/build-apple-core.sh`. Before, it used whatever core was left from an earlier
  build: after a `git pull` that changed the core, the Swift code failed to compile with
  an error about a name it could not find (the user ran into this). One script is now
  enough to build the app and to update it.
- What another person or a server sends is now always shown as one line, in the order
  it was written. Characters that start a new line when shown (such as the Unicode line
  separator) become a space, and the characters that force a direction of writing on
  what follows are dropped. Before, a message could be written so that part of it stood
  on a line of its own and looked like someone else's words. This holds for the lines of
  a page, topics, the pane of other channels and notifications. Found in the security
  review before the first release.
- Preparing the first release, 0.1.0, at the user's request. Squircle is now licensed
  under the Apache License 2.0: the text is in `LICENSE`, and the Rust crates name the
  license in their manifests. The copyright line reads "The Squircle Authors". The
  licenses of the dependencies were reviewed against it and none stands in the way (MIT, Apache-2.0, BSD-3-Clause, ISC, MPL-2.0, Unicode-3.0,
  CDLA-Permissive-2.0). The README starts with how to build the app from source, what is
  needed for it, and what to expect of an app that is signed for one Mac only. The version
  was already 0.1.0 in the Rust workspace and in the app's `Info.plist`.
- Three fixes from a security review of the code before the first release:
  - A server that stops reading what the app writes, while it keeps sending, could hold
    the connection for good: nothing more was read, the check for a dead connection did
    not run, and even disconnecting did nothing. A message the server does not accept
    within 60 seconds now ends the connection as "the server stopped answering", and
    closing a connection waits 5 seconds at most.
  - The connection settings can no longer print the server password when they are
    written out for diagnostics (`ConnectionSettings` in `squircle-ffi`). Nothing in the
    app printed them; this closes the door for later.
  - A message tag whose value holds a NUL character is refused instead of sent. The app
    sends no tags yet.
- Every line of a conversation now shows when it was said, as hours and minutes (`09:05`)
  to its left, on your Mac's clock and time zone. What a bouncer plays back keeps the time
  it was first said, when the server gives it (IRCv3 `server-time`); everything else gets
  the time it arrived. Where the day changes, and at the top of a page, the date is
  written between the lines, so that yesterday's words cannot be taken for today's. Resting
  the pointer on a time shows the date and the seconds. There is no setting to hide the
  times or to change their format yet.
- In the list of users, those who run the channel now stand out: the symbol of an
  operator (`@`, and `&` and `~` on servers that have them) sits on a filled badge, while
  other ranks show the symbol alone. The title shows how many operators there are, and
  resting the pointer on a name tells what its rank is called.
- The macOS app lists who is in the channel you are reading, in a pane to the right of
  the conversation. People of the highest rank come first, each with the symbol of their
  rank (such as `@` or `+`), and the title shows how many there are. The list follows
  joins, parts, quits, kicks, and changes of nickname and of rank. Your own nickname is in
  bold. Drag the pane's left edge to change its width; the button with two people in the
  toolbar hides and shows it. The list is empty while you are not connected. Clicking a
  name does nothing yet.
- For that, the core's event for a change of members now carries the whole list, in the
  order to show it, and reaches the app (`ConnectionEvent::MembersChanged`).
- The checks now audit the dependencies, at the user's request. `scripts/check.sh` runs
  `cargo audit` and `cargo deny check` after the other steps: a known vulnerability in a
  crate, a license that `deny.toml` does not list, or a crate from anywhere but crates.io
  fails the checks. Both tools have to be installed once
  (`cargo install --locked cargo-audit cargo-deny`); the script says so and stops when
  one is missing.
- The first audit found a vulnerability: `time` 0.3.45 (RUSTSEC-2026-0009, a denial of
  service when parsing dates in the RFC 2822 format). The crate is used only by the tests,
  to make certificates, and is not part of the app. It is updated to 0.3.55. The fixed
  versions need Rust 1.88, so the oldest Rust the project supports rises from 1.85 to 1.88.
- Development moved to the `develop` branch, at the user's request. Working branches start
  from `develop` and pull requests go to `develop`; `main` is for releases only. `develop`
  was created from `main` as it was on this day. How and when releases are made is not
  decided yet.
- The macOS app notifies of keywords. Add keywords in the settings (General): when
  somebody else says something that contains one, the app shows a notification and plays a
  sound, also while it is the frontmost app and when "Notify about" is set to nothing. A
  keyword is found anywhere in a message (Japanese puts no spaces between words), whatever
  the letter case and whether characters are full or half width. Your own messages do not
  notify. One message gives one notification at most. What a bouncer plays back stays
  silent by the same rules as for the other notifications. Up to 100 keywords of up to
  100 characters each are kept.

## 2026-12-26

- GitHub Actions is switched off while the repository is private, at the user's request:
  the minutes for private repositories ran out. The workflow is kept but starts only by
  hand, and its first lines say how to bring the automatic runs back once the repository
  is public. The checks it ran (formatting, lints, tests, generating the Swift bindings)
  are now in `scripts/check.sh`, to be run before each pull request, with the result
  written into the pull request. Nothing checks a pull request automatically any more.
- The macOS app notifies of messages that arrive while it is not the frontmost app. By
  default everything said in a channel or to you notifies; the settings (General) can
  narrow that to mentions and private messages, or switch it off. Mentions and private
  messages also play a sound. A newer notification of one conversation replaces the one
  before, and clicking a notification shows that conversation. What a bouncer plays back
  after connecting stays silent: a message with a time from the server (`server-time`)
  notifies only when it is at most 60 seconds old, and one without a time not within 10
  seconds of the server's welcome. Notifications need the app bundle
  (`scripts/build-macos-app.sh`); started with `swift run`, the app does not send them.
  New module `SquircleNotifications`.
- The macOS app shows what is said elsewhere in a strip below the page being read: the
  latest lines of every other channel and private conversation, of every connected
  server, in the order they arrive, each with its time and channel (and the server's name
  when several servers are saved). A click on a line shows its page. The strip can be
  dragged taller or shorter by its title bar, hidden, and cleared; it keeps the latest
  500 lines. What a bouncer plays back when we connect is left out: a message that the
  server dates more than two minutes before it arrives counts as history (this needs the
  `server-time` capability, which the core asks for). Compiled without warnings and tested
  on a Mac (185 of 187 tests pass; the other two cannot write their files in the checking
  environment and are untouched by this change). Not yet seen on screen.
- Channels can be added and removed in the list on the left. Each server has a plus button,
  and "Add Channel…" in its menu (right click): type a name, with or without `#`, and the
  channel is joined, shown, and saved with the server, so that it is joined on every later
  connection. A channel's menu has "Leave and Remove Channel": it leaves the channel
  (`PART`), removes its page and takes it off the server's saved channels, so that neither a
  reconnection nor the next connection goes back into it. A conversation with a person has
  "Close Conversation". Through a bouncer such as ZNC, leaving also makes the bouncer drop
  the channel (per ZNC's FAQ). Not yet tried on screen or on a real server.
- The app has an icon: a speech bubble in the shape of a squircle with a hash sign cut out,
  on teal. It is kept as an Icon Composer file in `apps/macos/Icon/AppIcon.icon`.
  `scripts/build-macos-app.sh` builds `target/Squircle.app` with the icon, an `Info.plist`
  (`apps/macos/Bundle/Info.plist`) and an ad hoc signature. The user built it and saw
  the icon in the Dock (macOS 27.3, Xcode 27.3).
- A lost connection is taken up again by itself. The core waits 5 seconds before the
  first new attempt and twice as long after each failure, up to 5 minutes; a session that
  stayed connected for a minute makes the wait short again. It goes back into the channels
  it was in, including one asked for just before the loss. It stops when you disconnect,
  and after the server has closed the connection three times in a row before welcoming us
  (what a wrong password looks like). Channels that need a key are not rejoined.
- A connection that has died without the system noticing is now detected: after 90
  seconds of silence the core asks the server to answer, and after another 60 seconds of
  silence it treats the connection as lost.
- The macOS app saves, for each server, whether to reconnect (on unless switched off, also
  for servers saved before). While waiting, the window title says so, the server's page
  says when the next attempt is, and what is typed is not sent. Disconnect stops the
  attempts.
- `squircle-engine`: `spawn_with_policy`, `Policy`, `KeepAlive`, `Reconnect`; events
  `Lost` and `Reconnecting`; `Disconnect::TimedOut`; `SendFailure::NotConnected`.
  `squircle-ffi`: `ConnectionSettings.reconnect`, events `ConnectionLost` and
  `Reconnecting`, `DisconnectReason::TimedOut`.
- The macOS app keeps a list of servers. Each has its address, nicknames, channels to
  join, the encodings to send and to read, and whether to connect when the app starts.
  The list is saved in `~/Library/Application Support/Squircle/servers.json`, readable by
  the user alone; passwords are kept in the keychain and never in that file. Any number of
  servers can be connected at once: the left side lists every server with the pages of its
  connection, which stay readable after the connection ends. The one-off connection form
  is gone.
- The macOS app has a settings window (Command-comma) for the whole app: the language of
  the app's texts (same as macOS, English or Japanese), light or dark, a colour theme
  (macOS colours, Paper, Ocean, Forest or Sakura), and the font, size and line spacing of
  conversations. Changes apply at once and are saved in the user's defaults. The existing
  screens are shown in the chosen language; messages written by the connection itself
  (such as "Connecting to …") are still English only.
- The connection form of the macOS app lets you choose the text encoding to send in and
  the one to read in (UTF-8, ISO-2022-JP, Shift_JIS, EUC-JP). Until now the app always
  used UTF-8, so Japanese on networks that use ISO-2022-JP was unreadable. A message that
  could not be sent because the encoding lacks one of its characters is reported on the
  page it was typed on.
- `squircle-ffi`: `ConnectionSettings` has `send_encoding` and `receive_encoding` in place
  of `legacy_encoding`. The two are independent.
- `squircle-net`: the wave dash and five other characters, which a Mac types under code
  points that the converter's Japanese tables do not know, are now sent as the JIS
  characters they are. Before, a message containing "〜" could not be sent in ISO-2022-JP.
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
