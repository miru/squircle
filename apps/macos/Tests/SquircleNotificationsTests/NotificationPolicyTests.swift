import Foundation
import SquircleNotifications
import SquircleSession
import SquircleSettings
import Testing

private let now = Date(timeIntervalSince1970: 1_767_225_600)

private func said(
    in page: String = "#rust",
    isChannel: Bool = true,
    mentionsUs: Bool = false,
    sentAt: Date? = nil,
    secondsSinceWelcome: TimeInterval? = 3600
) -> IncomingMessage {
    IncomingMessage(
        page: page,
        isChannel: isChannel,
        sender: "bob",
        text: "hello",
        isAction: false,
        mentionsUs: mentionsUs,
        sentAt: sentAt,
        secondsSinceWelcome: secondsSinceWelcome
    )
}

private func notifies(
    _ message: IncomingMessage,
    scope: NotificationScope = .all,
    hasKeyword: Bool = false,
    appIsActive: Bool = false
) -> Bool {
    NotificationPolicy.shouldNotify(
        message, scope: scope, hasKeyword: hasKeyword, appIsActive: appIsActive, now: now
    )
}

@Suite struct NotificationPolicyTests {
    @Test func aMessageInTheBackgroundNotifies() {
        #expect(notifies(said()))
    }

    @Test func nothingNotifiesWhileTheAppIsInFront() {
        #expect(!notifies(said(), appIsActive: true))
        #expect(!notifies(said(isChannel: false), appIsActive: true))
    }

    @Test func switchedOffNothingNotifies() {
        #expect(!notifies(said(mentionsUs: true), scope: .off))
        #expect(!notifies(said(in: "bob", isChannel: false), scope: .off))
    }

    @Test func theNarrowChoiceKeepsMentionsAndPrivateMessages() {
        #expect(!notifies(said(), scope: .mentionsAndPrivate))
        #expect(notifies(said(mentionsUs: true), scope: .mentionsAndPrivate))
        #expect(notifies(said(in: "bob", isChannel: false), scope: .mentionsAndPrivate))
    }

    @Test func whatABouncerPlaysBackWithItsOldTimeDoesNotNotify() {
        let old = now.addingTimeInterval(-NotificationPolicy.oldestLive - 1)
        #expect(!notifies(said(sentAt: old)))
        #expect(!notifies(said(mentionsUs: true, sentAt: old)))
    }

    @Test func aTimedMessageThatIsFreshNotifiesEvenRightAfterTheWelcome() {
        #expect(notifies(said(sentAt: now.addingTimeInterval(-2), secondsSinceWelcome: 1)))
        // A server's clock can be a little ahead of ours.
        #expect(notifies(said(sentAt: now.addingTimeInterval(5), secondsSinceWelcome: 1)))
    }

    @Test func withoutATimeNothingNotifiesRightAfterTheWelcome() {
        #expect(!notifies(said(secondsSinceWelcome: 0)))
        #expect(!notifies(said(secondsSinceWelcome: NotificationPolicy.quietAfterWelcome - 0.5)))
        #expect(notifies(said(secondsSinceWelcome: NotificationPolicy.quietAfterWelcome)))
        // Not welcomed at all: it cannot be told apart from a playback.
        #expect(!notifies(said(secondsSinceWelcome: nil)))
    }

    @Test func aKeywordNotifiesEvenWhileTheAppIsInFront() {
        #expect(notifies(said(), hasKeyword: true, appIsActive: true))
        #expect(notifies(said(in: "bob", isChannel: false), hasKeyword: true, appIsActive: true))
    }

    @Test func aKeywordNotifiesWhateverTheChoiceForOtherMessages() {
        #expect(notifies(said(), scope: .mentionsAndPrivate, hasKeyword: true))
        #expect(notifies(said(), scope: .off, hasKeyword: true))
        #expect(notifies(said(), scope: .off, hasKeyword: true, appIsActive: true))
    }

    @Test func aKeywordInWhatABouncerPlaysBackDoesNotNotify() {
        let old = now.addingTimeInterval(-NotificationPolicy.oldestLive - 1)
        #expect(!notifies(said(sentAt: old), hasKeyword: true))
        #expect(!notifies(said(sentAt: old), hasKeyword: true, appIsActive: true))
        #expect(!notifies(said(secondsSinceWelcome: 0), hasKeyword: true, appIsActive: true))
        #expect(!notifies(said(secondsSinceWelcome: nil), hasKeyword: true))
    }
}
