import Foundation
import SquircleNotifications
import SquircleSession
import SquircleSettings
import Testing

private let cafe = UUID()

private func said(
    in page: String = "#rust",
    isChannel: Bool = true,
    text: String = "hello",
    isAction: Bool = false,
    mentionsUs: Bool = false
) -> IncomingMessage {
    IncomingMessage(
        page: page,
        isChannel: isChannel,
        sender: "bob",
        text: text,
        isAction: isAction,
        mentionsUs: mentionsUs,
        sentAt: nil,
        secondsSinceWelcome: 3600
    )
}

@MainActor
private final class Setup {
    var scope = NotificationScope.all
    var active = false
    var keywords: [String] = []
    var posted: [MessageNotification] = []
    var time = Date(timeIntervalSince1970: 1_800_000_000)
    private(set) var notifier: MessageNotifier!

    init(serverName: String? = "Cafe") {
        notifier = MessageNotifier(
            scope: { [unowned self] in scope },
            keywords: { [unowned self] in keywords },
            appIsActive: { [unowned self] in active },
            now: { [unowned self] in time },
            serverName: { $0 == cafe ? serverName : nil },
            post: { [unowned self] in posted.append($0) }
        )
    }
}

@Suite @MainActor struct MessageNotifierTests {
    @Test func aChannelMessageNamesTheChannelTheServerAndTheSender() {
        let setup = Setup()
        setup.notifier.received(said(), on: cafe)
        #expect(setup.posted == [MessageNotification(
            id: "\(cafe.uuidString)/#rust",
            title: "#rust — Cafe",
            body: "bob: hello",
            playsSound: false,
            server: cafe,
            page: "#rust"
        )])
    }

    @Test func aPrivateMessageIsTitledWithTheSenderAndPlaysASound() {
        let setup = Setup()
        setup.notifier.received(said(in: "bob", isChannel: false, text: "psst"), on: cafe)
        #expect(setup.posted.first?.title == "bob — Cafe")
        #expect(setup.posted.first?.body == "psst")
        #expect(setup.posted.first?.playsSound == true)
    }

    @Test func aMentionPlaysASound() {
        let setup = Setup()
        setup.notifier.received(said(mentionsUs: true), on: cafe)
        #expect(setup.posted.first?.playsSound == true)
    }

    @Test func anActionReadsAsOne() {
        let setup = Setup()
        setup.notifier.received(said(text: "waves", isAction: true), on: cafe)
        setup.notifier.received(said(in: "bob", isChannel: false, text: "waves", isAction: true), on: cafe)
        #expect(setup.posted.map(\.body) == ["* bob waves", "* bob waves"])
    }

    @Test func messagesOfOneConversationShareAnIdentifierWhateverTheLetterCase() {
        let setup = Setup()
        setup.notifier.received(said(in: "#Rust"), on: cafe)
        setup.notifier.received(said(in: "#rust"), on: cafe)
        #expect(Set(setup.posted.map(\.id)).count == 1)
    }

    @Test func aServerThatIsNoLongerSavedIsLeftOutOfTheTitle() {
        let setup = Setup(serverName: nil)
        setup.notifier.received(said(), on: cafe)
        #expect(setup.posted.first?.title == "#rust")
    }

    @Test func aLongMessageIsCutShort() {
        let setup = Setup()
        setup.notifier.received(said(in: "bob", isChannel: false, text: String(repeating: "あ", count: 1000)), on: cafe)
        let body = setup.posted.first?.body ?? ""
        #expect(body.count == MessageNotifier.longestBody)
        #expect(body.hasSuffix("…"))
    }

    @Test func nothingIsPostedWhileTheAppIsInFrontOrSwitchedOff() {
        let setup = Setup()
        setup.active = true
        setup.notifier.received(said(), on: cafe)
        setup.active = false
        setup.scope = .off
        setup.notifier.received(said(), on: cafe)
        #expect(setup.posted.isEmpty)
        setup.scope = .mentionsAndPrivate
        setup.notifier.received(said(), on: cafe)
        setup.notifier.received(said(mentionsUs: true), on: cafe)
        #expect(setup.posted.count == 1)
    }

    @Test func aKeywordIsNotifiedOnceWithASoundEvenWhileTheAppIsInFront() {
        let setup = Setup()
        setup.keywords = ["deploy", "障害"]
        setup.active = true
        setup.notifier.received(said(text: "Deploy finished, 障害なし"), on: cafe)
        #expect(setup.posted == [MessageNotification(
            id: "\(cafe.uuidString)/#rust",
            title: "#rust — Cafe",
            body: "bob: Deploy finished, 障害なし",
            playsSound: true,
            server: cafe,
            page: "#rust"
        )])
    }

    @Test func aKeywordIsNotifiedOnceInTheBackgroundToo() {
        let setup = Setup()
        setup.keywords = ["deploy"]
        setup.notifier.received(said(text: "deploy now", mentionsUs: true), on: cafe)
        #expect(setup.posted.count == 1)
        #expect(setup.posted.first?.playsSound == true)
    }

    @Test func aKeywordIsNotifiedWhenOtherNotificationsAreSwitchedOff() {
        let setup = Setup()
        setup.keywords = ["deploy"]
        setup.scope = .off
        setup.notifier.received(said(text: "time to deploy"), on: cafe)
        setup.notifier.received(said(text: "something else"), on: cafe)
        #expect(setup.posted.map(\.body) == ["bob: time to deploy"])
    }

    @Test func aKeywordInAnActionCounts() {
        let setup = Setup()
        setup.keywords = ["deploy"]
        setup.active = true
        setup.notifier.received(said(text: "starts the deploy", isAction: true), on: cafe)
        #expect(setup.posted.map(\.body) == ["* bob starts the deploy"])
    }

    @Test func withoutAKeywordInItAMessageInFrontStaysSilent() {
        let setup = Setup()
        setup.keywords = ["deploy"]
        setup.active = true
        setup.notifier.received(said(text: "hello"), on: cafe)
        #expect(setup.posted.isEmpty)
    }

    @Test func theKeywordsInForceAreReadForEveryMessage() {
        let setup = Setup()
        setup.active = true
        setup.notifier.received(said(text: "deploy"), on: cafe)
        setup.keywords = ["deploy"]
        setup.notifier.received(said(text: "deploy"), on: cafe)
        #expect(setup.posted.count == 1)
    }

    @Test func soundsThatFollowEachOtherCloselyAreNotPlayed() {
        let setup = Setup()
        // Private messages, each of which would play a sound.
        setup.notifier.received(said(in: "bob", isChannel: false), on: cafe)
        setup.time += 0.5
        setup.notifier.received(said(in: "carol", isChannel: false), on: cafe)
        setup.time += MessageNotifier.shortestGapBetweenSounds - 0.6
        setup.notifier.received(said(in: "bob", isChannel: false), on: cafe)
        // Every one of them is still shown.
        #expect(setup.posted.map(\.playsSound) == [true, false, false])

        setup.time += 0.2
        setup.notifier.received(said(in: "bob", isChannel: false), on: cafe)
        #expect(setup.posted.last?.playsSound == true)
    }

    @Test func aSilentNotificationDoesNotHoldBackTheNextSound() {
        let setup = Setup()
        setup.notifier.received(said(), on: cafe)
        setup.notifier.received(said(in: "bob", isChannel: false), on: cafe)
        #expect(setup.posted.map(\.playsSound) == [false, true])
    }

    @Test func thereAreOnlySoManyNotificationsInAWhile() {
        let setup = Setup()
        let most = MessageNotifier.mostInAWhile
        for number in 0..<most + 5 {
            setup.notifier.received(said(in: "#c\(number)"), on: cafe)
        }
        #expect(setup.posted.count == most)
        // What is meant for us is not crowded out by the rest, but is
        // counted as well: anybody can write to us.
        for number in 0..<most + 5 {
            setup.notifier.received(said(in: "u\(number)", isChannel: false), on: cafe)
        }
        #expect(setup.posted.count == most * 2)

        setup.time += MessageNotifier.aWhile + 0.1
        setup.notifier.received(said(), on: cafe)
        setup.notifier.received(said(in: "bob", isChannel: false), on: cafe)
        #expect(setup.posted.count == most * 2 + 2)
    }

    @Test func aClockSetBackDoesNotSilenceNotifications() {
        let setup = Setup()
        for _ in 0..<MessageNotifier.mostInAWhile { setup.notifier.received(said(), on: cafe) }
        setup.time -= 3600
        setup.notifier.received(said(), on: cafe)
        #expect(setup.posted.count == MessageNotifier.mostInAWhile + 1)
    }

    @Test func namesWithDirectionOrControlCharactersAreCleanedInNotifications() {
        let setup = Setup(serverName: "Cafe\u{202E}bad")
        let tricky = IncomingMessage(
            page: "#rust\u{202E}live\u{7}",
            isChannel: true,
            sender: "bob\u{202E}\u{2028}admin",
            text: "hello",
            isAction: false,
            mentionsUs: false,
            sentAt: nil,
            secondsSinceWelcome: 3600
        )
        setup.notifier.received(tricky, on: cafe)
        #expect(setup.posted.first?.title == "#rustlive — Cafebad")
        #expect(setup.posted.first?.body == "bob admin: hello")
    }
}
