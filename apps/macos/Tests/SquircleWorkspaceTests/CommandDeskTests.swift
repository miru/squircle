import Foundation
import SquircleCore
import SquircleServers
import SquircleSession
import SquircleTestSupport
import SquircleWorkspace
import Testing

private let cafe = ServerProfile(name: "Cafe", host: "irc.example.net", nick: "alice")

/// Commands given by menus and buttons.
@Suite @MainActor struct CommandDeskTests {
    private let fake = FakeConnection()
    private let home = Workspace.Place(server: cafe.id)
    private let rust = Workspace.Place(server: cafe.id, buffer: BufferID(name: "#rust"))

    /// Connected and, unless told otherwise, welcomed, reading `#rust`.
    private func desk(welcomed: Bool = true) async throws -> CommandDesk {
        let fake = fake
        let list = ServerList(storage: MemoryServerStorage(), vault: MemoryVault())
        try list.save(cafe, password: .keep)
        let workspace = Workspace(
            servers: list, makeSession: { ConnectionModel(open: { _, _ in fake }) }
        )
        workspace.connect(cafe.id)
        let session = try #require(workspace.sessions[cafe.id])
        if welcomed {
            session.onEvent(event: .registered(nick: "alice"))
            session.onEvent(event: .channelJoined(channel: "#rust"))
            session.onEvent(event: .topicChanged(channel: "#rust", topic: "Welcome"))
            #expect(await waitUntil(seconds: 3) { session.buffer(named: "#rust")?.topic != nil })
        }
        workspace.select(welcomed ? rust : home)
        return CommandDesk(workspace: workspace)
    }

    @Test func aFormOpensWithWhatIsKnown() async throws {
        let desk = try await desk()
        desk.give(.topic, at: rust)
        #expect(desk.request?.form[.channel] == "#rust")
        #expect(desk.request?.form[.topic] == "Welcome")
        desk.give(.nick, at: rust)
        #expect(desk.request?.form[.newNick] == "alice")
        desk.give(.kick, at: rust, person: "bob")
        #expect(desk.request?.form.outgoing == .raw("KICK #rust bob"))
        #expect(fake.lines.isEmpty)
    }

    @Test func whatNeedsNothingMoreIsDoneAtOnce() async throws {
        let desk = try await desk()
        desk.give(.back, at: rust)
        #expect(fake.lines == ["AWAY"])
        desk.give(.query, at: rust, person: "bob")
        #expect(desk.workspace.selectedSession?.selected.name == "bob")
        #expect(desk.request == nil)
    }

    @Test func lookingSomebodyUpShowsWhereTheAnswerComes() async throws {
        let desk = try await desk()
        desk.give(.whois, at: rust, person: "bob")
        #expect(fake.lines == ["WHOIS bob"])
        #expect(desk.workspace.selection == home)
    }

    @Test func aRankIsChangedInTheChannelItWasChosenIn() async throws {
        let desk = try await desk()
        desk.change(.giveOperator, of: "bob", at: rust)
        #expect(fake.lines == ["MODE #rust +o bob"])
    }

    @Test func beforeTheWelcomeThereIsOnlyLeaving() async throws {
        let desk = try await desk(welcomed: false)
        for kind in CommandKind.allCases {
            #expect(desk.canGive(kind, at: home) == (kind == .quit), "\(kind)")
            #expect(!desk.canGive(kind, at: nil))
        }
        desk.give(.topic, at: home)
        #expect(desk.request == nil)
    }

    @Test func anActionNeedsAPageToSayItOn() async throws {
        let desk = try await desk()
        #expect(desk.canGive(.action, at: rust))
        #expect(!desk.canGive(.action, at: home))
    }

    @Test func textTooLongIsNotGiven() async throws {
        let desk = try await desk()
        fake.cutText(after: 1)
        #expect(!desk.perform(.action(target: "#rust", text: "abcdef"), kind: .action, at: rust))
        #expect(fake.messages.isEmpty)
    }

    /// On a conversation's own page, opening one means one with somebody
    /// else, so there is something to ask.
    @Test func openingAConversationFromAnotherAsksWithWhom() async throws {
        let desk = try await desk()
        desk.give(.query, at: rust, person: "bob")
        let bob = try #require(desk.workspace.selection)
        desk.give(.query, at: bob)
        #expect(desk.request?.form.kind == .query)
        #expect(desk.request?.form[.person] == "")
        #expect(desk.asks(.query, at: bob))
        #expect(!desk.asks(.whois, at: bob))
        #expect(!desk.asks(.query, at: rust, person: "carol"))
        #expect(desk.asks(.whois, at: rust))
        #expect(!desk.asks(.back, at: rust))
    }
}
