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
    var posted: [MessageNotification] = []
    private(set) var notifier: MessageNotifier!

    init(serverName: String? = "Cafe") {
        notifier = MessageNotifier(
            scope: { [unowned self] in scope },
            appIsActive: { [unowned self] in active },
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
}
