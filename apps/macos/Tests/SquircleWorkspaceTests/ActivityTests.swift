import Foundation
import SquircleCore
import SquircleServers
import SquircleSession
import SquircleTestSupport
import SquircleWorkspace
import Testing

/// A clock that a test sets.
@MainActor
private final class Clock {
    var now = Date(timeIntervalSince1970: 1_798_246_923)
}

private let cafe = ServerProfile(name: "Cafe", host: "irc.example.net", nick: "alice")
private let club = ServerProfile(name: "Club", host: "irc.example.org", nick: "alicia")

/// A workspace with both servers connected and welcomed, reading `#rust`
/// on the first. `#swift` is there too.
@MainActor
private func busyWorkspace() async throws -> (Workspace, Clock) {
    let list = ServerList(storage: MemoryServerStorage(), vault: MemoryVault())
    try list.save(cafe, password: .keep)
    try list.save(club, password: .keep)
    let clock = Clock()
    let workspace = Workspace(
        servers: list,
        makeSession: { ConnectionModel(open: { _, _ in FakeConnection() }) },
        now: { clock.now }
    )
    for (profile, nick) in [(cafe, "alice"), (club, "alicia")] {
        workspace.connect(profile.id)
        workspace.sessions[profile.id]?.onEvent(event: .registered(nick: nick))
    }
    let session = try #require(workspace.sessions[cafe.id])
    session.onEvent(event: .channelJoined(channel: "#rust"))
    session.onEvent(event: .channelJoined(channel: "#swift"))
    #expect(await waitUntil(seconds: 3) { session.buffer(named: "#swift")?.isJoined == true })
    workspace.select(Workspace.Place(server: cafe.id, buffer: BufferID(name: "#rust")))
    return (workspace, clock)
}

private func said(
    by who: String, in target: String, _ text: String, at time: String? = nil
) -> ConnectionEvent {
    .received(message: IrcMessage(
        tags: time.map { [IrcTag(key: "time", value: $0)] } ?? [],
        source: IrcSource(name: who, user: nil, host: nil),
        command: "PRIVMSG",
        params: [target, text]
    ))
}

@Suite @MainActor struct WorkspaceActivityTests {
    @Test func whatIsSaidElsewhereIsListedAndWhatIsSaidHereIsNot() async throws {
        let (workspace, clock) = try await busyWorkspace()
        let session = try #require(workspace.sessions[cafe.id])
        session.onEvent(event: said(by: "bob", in: "#rust", "here"))
        session.onEvent(event: said(by: "carol", in: "#swift", "elsewhere"))
        #expect(await waitUntil(seconds: 3) { workspace.activity.entries.count == 2 })

        let swift = Workspace.Place(server: cafe.id, buffer: BufferID(name: "#swift"))
        #expect(workspace.otherActivity.map(\.text) == ["<carol> elsewhere"])
        #expect(workspace.otherActivity.first?.place == swift)
        #expect(workspace.otherActivity.first?.bufferName == "#swift")
        // No time came with it: it is the time it arrived.
        #expect(workspace.otherActivity.first?.time == clock.now)

        // Going there swaps what counts as elsewhere.
        workspace.select(swift)
        #expect(workspace.otherActivity.map(\.text) == ["<bob> here"])
    }

    @Test func otherServersAndPrivateConversationsAreListedInTheOrderTheyArrive() async throws {
        let (workspace, _) = try await busyWorkspace()
        let cafeSession = try #require(workspace.sessions[cafe.id])
        let clubSession = try #require(workspace.sessions[club.id])

        clubSession.onEvent(event: said(by: "dave", in: "#go", "one"))
        #expect(await waitUntil(seconds: 3) { workspace.activity.entries.count == 1 })
        cafeSession.onEvent(event: said(by: "bob", in: "alice", "two"))
        #expect(await waitUntil(seconds: 3) { workspace.activity.entries.count == 2 })
        clubSession.onEvent(event: said(by: "dave", in: "#go", "three"))
        #expect(await waitUntil(seconds: 3) { workspace.activity.entries.count == 3 })

        #expect(workspace.otherActivity.map(\.text) == ["<dave> one", "<bob> two", "<dave> three"])
        #expect(workspace.otherActivity.map(\.place) == [
            Workspace.Place(server: club.id, buffer: BufferID(name: "#go")),
            Workspace.Place(server: cafe.id, buffer: BufferID(name: "bob")),
            Workspace.Place(server: club.id, buffer: BufferID(name: "#go")),
        ])
        // Each entry can be told from the others.
        #expect(Set(workspace.otherActivity.map(\.id)).count == 3)
    }

    @Test func theSameChannelNameOnAnotherServerIsElsewhere() async throws {
        let (workspace, _) = try await busyWorkspace()
        let clubSession = try #require(workspace.sessions[club.id])
        clubSession.onEvent(event: said(by: "dave", in: "#rust", "another #rust"))
        #expect(await waitUntil(seconds: 3) { workspace.activity.entries.count == 1 })

        #expect(workspace.otherActivity.map(\.text) == ["<dave> another #rust"])
    }

    @Test func ourOwnWordsAreListedOnceWeReadAnotherPage() async throws {
        let (workspace, _) = try await busyWorkspace()
        workspace.sessions[cafe.id]?.submit("good morning")
        #expect(workspace.otherActivity.isEmpty)

        workspace.select(Workspace.Place(server: cafe.id, buffer: BufferID(name: "#swift")))
        #expect(workspace.otherActivity.map(\.text) == ["<alice> good morning"])
    }

    @Test func historyPlayedBackByABouncerIsLeftOut() async throws {
        let (workspace, clock) = try await busyWorkspace()
        let session = try #require(workspace.sessions[cafe.id])
        // The clock stands at 2026-12-26 01:02:03 UTC.
        session.onEvent(event: said(by: "bob", in: "#swift", "last night", at: "2026-12-25T14:00:00.000Z"))
        session.onEvent(event: said(by: "bob", in: "#swift", "three minutes ago", at: "2026-12-26T00:59:03.000Z"))
        session.onEvent(event: said(by: "bob", in: "#swift", "a minute ago", at: "2026-12-26T01:01:03.000Z"))
        session.onEvent(event: said(by: "bob", in: "#swift", "just now", at: "2026-12-26T01:02:02.500Z"))
        #expect(await waitUntil(seconds: 3) { session.buffer(named: "#swift")?.lines.count == 4 })

        #expect(workspace.otherActivity.map(\.text) == ["<bob> a minute ago", "<bob> just now"])
        // The time is the one the server gave.
        let last = try #require(workspace.otherActivity.last?.time)
        #expect(abs(last.timeIntervalSince(clock.now) + 0.5) < 0.01)
        // All of it is still on the channel's page, and unread.
        #expect(session.buffer(named: "#swift")?.unread == 4)
    }

    @Test func aServerClockThatRunsAheadDoesNotPutEntriesInTheFuture() async throws {
        let (workspace, clock) = try await busyWorkspace()
        let session = try #require(workspace.sessions[cafe.id])
        session.onEvent(event: said(by: "bob", in: "#swift", "early", at: "2026-12-26T01:02:33.000Z"))
        #expect(await waitUntil(seconds: 3) { workspace.activity.entries.count == 1 })

        #expect(workspace.otherActivity.first?.time == clock.now)
    }

    @Test func whatWasSaidOnARemovedPageIsNoLongerListed() async throws {
        let (workspace, _) = try await busyWorkspace()
        let session = try #require(workspace.sessions[cafe.id])
        session.onEvent(event: said(by: "carol", in: "#swift", "going"))
        session.onEvent(event: said(by: "bob", in: "alice", "staying"))
        #expect(await waitUntil(seconds: 3) { workspace.activity.entries.count == 2 })

        session.close(BufferID(name: "#swift"))
        #expect(workspace.otherActivity.map(\.text) == ["<bob> staying"])
    }

    @Test func removingAServerTakesItsEntriesAway() async throws {
        let (workspace, _) = try await busyWorkspace()
        workspace.sessions[cafe.id]?.onEvent(event: said(by: "carol", in: "#swift", "cafe"))
        workspace.sessions[club.id]?.onEvent(event: said(by: "dave", in: "#go", "club"))
        #expect(await waitUntil(seconds: 3) { workspace.activity.entries.count == 2 })

        try workspace.remove(club.id)
        #expect(workspace.activity.entries.map(\.text) == ["<carol> cafe"])
    }

    @Test func aServerAddedLaterIsListenedToAsWell() async throws {
        let (workspace, _) = try await busyWorkspace()
        let pub = ServerProfile(name: "Pub", host: "irc.example.com", nick: "al")
        try workspace.save(pub)
        workspace.select(Workspace.Place(server: cafe.id, buffer: BufferID(name: "#rust")))
        workspace.connect(pub.id)
        workspace.sessions[pub.id]?.onEvent(event: .registered(nick: "al"))
        workspace.sessions[pub.id]?.onEvent(event: said(by: "erin", in: "#ale", "cheers"))
        #expect(await waitUntil(seconds: 3) { workspace.activity.entries.count == 1 })

        #expect(workspace.otherActivity.first?.place.server == pub.id)
    }
}

@Suite @MainActor struct ActivityFeedTests {
    private let place = Workspace.Place(server: UUID(), buffer: BufferID(name: "#rust"))
    private let time = Date(timeIntervalSince1970: 1_798_246_923)

    @Test func keepsOnlyTheLatestEntries() {
        let feed = ActivityFeed(limit: 3)
        for number in 1...5 {
            feed.add(place: place, bufferName: "#rust", text: "line \(number)", time: time)
        }
        #expect(feed.entries.map(\.text) == ["line 3", "line 4", "line 5"])
        // Entries keep their identity when older ones go.
        #expect(feed.entries.map(\.id) == [2, 3, 4])
    }

    @Test func canBeCleared() {
        let feed = ActivityFeed()
        feed.add(place: place, bufferName: "#rust", text: "one", time: time)
        feed.clear()
        #expect(feed.entries.isEmpty)

        // What comes later is not mistaken for what was cleared.
        feed.add(place: place, bufferName: "#rust", text: "two", time: time)
        #expect(feed.entries.map(\.id) == [1])
    }
}
