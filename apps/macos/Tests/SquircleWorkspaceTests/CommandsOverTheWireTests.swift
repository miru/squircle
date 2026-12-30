import Foundation
import SquircleCore
import SquircleServers
import SquircleSession
import SquircleTestSupport
import SquircleWorkspace
import Testing

/// Every command, from what a menu item and a form do, through the core
/// and a socket to a server on this machine, and its answer back to the
/// pages.
@Suite(.serialized) @MainActor struct CommandsOverTheWireTests {
    /// The app as far as there are no views, in `#rust` on a server.
    @MainActor
    private struct App {
        let server: LoopbackServer
        let desk: CommandDesk
        let id: UUID
        let session: ConnectionModel

        init(in channel: String = "#rust") async throws {
            server = try LoopbackServer()
            var profile = ServerProfile(
                name: "Here", host: "127.0.0.1", port: server.port, useTls: false, nick: "alice"
            )
            profile.channels = [channel]
            profile.reconnects = false
            let list = ServerList(storage: MemoryServerStorage(), vault: MemoryVault())
            try list.save(profile, password: .keep)
            let workspace = Workspace(servers: list, makeSession: { ConnectionModel() })
            id = profile.id
            desk = CommandDesk(workspace: workspace)
            workspace.connect(id)
            let session = try #require(workspace.sessions[id])
            self.session = session
            #expect(await waitUntil { session.buffer(named: channel)?.members.count == 3 })
            workspace.select(place(channel))
        }

        func place(_ name: String) -> Workspace.Place {
            Workspace.Place(server: id, buffer: BufferID(name: name))
        }

        func page(_ name: String) -> [String] {
            session.buffer(named: name)?.lines.map(\.text) ?? []
        }

        var serverPage: [String] { session.buffers[0].lines.map(\.text) }

        /// Chooses a command, fills in its form if one opens, and gives it.
        func give(
            _ kind: CommandKind, on page: String = "#rust", person: String? = nil,
            _ values: [CommandForm.Field: String] = [:]
        ) throws {
            desk.request = nil
            desk.give(kind, at: place(page), person: person)
            guard let request = desk.request else {
                #expect(values.isEmpty, "No form opened for \(kind).")
                return
            }
            var form = request.form
            for (field, value) in values { form[field] = value }
            let outgoing = try #require(form.outgoing)
            #expect(desk.perform(outgoing, kind: kind, at: request.place))
        }

        func arrives(_ line: String) async -> Bool {
            await waitUntil { server.lines.contains(line) }
        }
    }

    @Test func whatIsSaid() async throws {
        let app = try await App()
        defer { app.server.stop() }
        try app.give(.action, [.text: "waves to all"])
        #expect(await app.arrives("PRIVMSG #rust :\u{1}ACTION waves to all\u{1}"))
        #expect(app.page("#rust").last == "* alice waves to all")
        try app.give(.message, [.recipient: "bob", .text: "a secret"])
        #expect(await app.arrives("PRIVMSG bob :a secret"))
        #expect(app.session.buffer(named: "bob") == nil)
        try app.give(.notice, person: "bob", [.text: "take note"])
        #expect(await app.arrives("NOTICE bob :take note"))
        try app.give(.query, person: "bob")
        #expect(app.session.selected.name == "bob")
        try app.give(.query, on: "bob", [.person: "nobody", .firstWords: "hello there"])
        #expect(await app.arrives("PRIVMSG nobody :hello there"))
        #expect(await waitUntil { app.page("nobody").last?.contains("No such nick/channel") == true })
    }

    @Test func whatIsDoneInAChannel() async throws {
        let app = try await App()
        defer { app.server.stop() }
        try app.give(.topic, [.topic: "all are welcome"])
        #expect(await app.arrives("TOPIC #rust :all are welcome"))
        #expect(await waitUntil { app.session.buffer(named: "#rust")?.topic == "all are welcome" })
        try app.give(.topic, [.topic: ""])
        #expect(await app.arrives("TOPIC #rust :"))
        #expect(await waitUntil { (app.session.buffer(named: "#rust")?.topic ?? "").isEmpty })
        try app.give(.invite, person: "dave")
        #expect(await app.arrives("INVITE dave #rust"))
        app.desk.change(.giveVoice, of: "carol", at: app.place("#rust"))
        #expect(await app.arrives("MODE #rust +v carol"))
        #expect(await waitUntil {
            app.session.buffer(named: "#rust")?.members.contains { $0.nick == "carol" && $0.rank == "+" } == true
        })
        try app.give(.mode)
        #expect(await app.arrives("MODE #rust"))
        #expect(await waitUntil { app.serverPage.contains { $0.contains("+nt") } })
        try app.give(.kick, person: "carol", [.reason: "too loud"])
        #expect(await app.arrives("KICK #rust carol :too loud"))
        #expect(await waitUntil { app.session.buffer(named: "#rust")?.members.count == 2 })
        try app.give(.part, [.reason: "see you all"])
        #expect(await app.arrives("PART #rust :see you all"))
        #expect(await waitUntil { app.session.buffer(named: "#rust")?.isJoined == false })
    }

    @Test func whatConcernsOurselves() async throws {
        let app = try await App()
        defer { app.server.stop() }
        try app.give(.away, [.awayReason: "at lunch"])
        #expect(await app.arrives("AWAY :at lunch"))
        #expect(await waitUntil { app.serverPage.contains { $0.contains("marked as being away") } })
        try app.give(.back)
        #expect(await app.arrives("AWAY"))
        try app.give(.whois, person: "bob")
        #expect(await app.arrives("WHOIS bob"))
        #expect(app.session.selected.kind == .server)
        #expect(await waitUntil { app.serverPage.contains { $0.contains("Real Name") } })
        try app.give(.nick, [.newNick: "bob"])
        #expect(await waitUntil { app.serverPage.contains { $0.contains("already in use") } })
        #expect(app.session.ownNick == "alice")
        try app.give(.nick, [.newNick: "alicia"])
        #expect(await waitUntil { app.session.ownNick == "alicia" })
        try app.give(.raw, [.line: "LUSERS"])
        #expect(await app.arrives("LUSERS"))
        try app.give(.join, [.channel: "locked"])
        #expect(await waitUntil { app.serverPage.contains { $0.contains("(+k)") } })
        try app.give(.join, [.channel: "locked", .key: "sesame"])
        #expect(await app.arrives("JOIN #locked sesame"))
        #expect(await waitUntil { app.session.buffer(named: "#locked")?.isJoined == true })
        try app.give(.quit, [.reason: "good night"])
        #expect(await app.arrives("QUIT :good night"))
        #expect(await waitUntil { !app.session.isActive })
    }

    @Test func aRefusalIsShownWhereItWasAskedFor() async throws {
        let app = try await App(in: "#strict")
        defer { app.server.stop() }
        try app.give(.kick, on: "#strict", person: "bob")
        #expect(await app.arrives("KICK #strict bob"))
        #expect(await waitUntil {
            app.page("#strict").contains { $0.contains("You're not channel operator") }
        })
        #expect(app.session.buffer(named: "#strict")?.members.count == 3)
    }

    /// The same commands typed after a slash.
    @Test func whatIsTyped() async throws {
        let app = try await App()
        defer { app.server.stop() }
        for (typed, sent) in [
            ("/me waves", "PRIVMSG #rust :\u{1}ACTION waves\u{1}"),
            ("/msg bob a secret", "PRIVMSG bob :a secret"),
            ("/notice bob take note", "NOTICE bob :take note"),
            ("/topic all are welcome", "TOPIC #rust :all are welcome"),
            ("/invite dave", "INVITE dave #rust"),
            ("/kick carol too loud", "KICK #rust carol :too loud"),
            ("/mode #rust +m", "MODE #rust +m"),
            ("/whois bob", "WHOIS bob"),
            ("/away at lunch", "AWAY :at lunch"),
            ("/away", "AWAY"),
            ("/nick alicia", "NICK alicia"),
            ("/raw LUSERS", "LUSERS"),
            ("/quote LINKS", "LINKS"),
            ("/join #swift", "JOIN #swift"),
            ("//slash", "PRIVMSG #rust /slash"),
            ("/part see you", "PART #rust :see you"),
            ("/quit good night", "QUIT :good night"),
        ] {
            app.desk.workspace.select(app.place("#rust"))
            app.session.submit(typed)
            #expect(await app.arrives(sent), "\(typed): \(app.server.lines)")
        }
    }
}
