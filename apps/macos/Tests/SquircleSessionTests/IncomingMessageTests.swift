import Foundation
import SquircleCore
import SquircleSession
import Testing

private func message(
    from source: String,
    _ command: String,
    _ params: String...,
    time: String? = nil
) -> IrcMessage {
    IrcMessage(
        tags: time.map { [IrcTag(key: "time", value: $0)] } ?? [],
        source: IrcSource(name: source, user: nil, host: nil),
        command: command,
        params: params
    )
}

@Suite struct IncomingMessageTests {
    @Test func wordsInAChannelBelongToThatChannel() throws {
        let said = try #require(IncomingMessage(message(from: "bob", "PRIVMSG", "#rust", "hello"), ownNick: "alice"))
        #expect(said.page == "#rust")
        #expect(said.isChannel)
        #expect(said.sender == "bob")
        #expect(said.text == "hello")
        #expect(!said.isAction)
        #expect(!said.mentionsUs)
        #expect(said.sentAt == nil)
    }

    @Test func wordsSaidToUsBelongToTheConversationWithTheSender() throws {
        let said = try #require(IncomingMessage(message(from: "bob", "PRIVMSG", "alice", "psst"), ownNick: "alice"))
        #expect(said.page == "bob")
        #expect(!said.isChannel)
    }

    @Test func ourOwnWordsPlayedBackAreNotIncoming() {
        #expect(IncomingMessage(message(from: "Alice", "PRIVMSG", "#rust", "hi"), ownNick: "alice") == nil)
        #expect(IncomingMessage(message(from: "alice", "PRIVMSG", "bob", "hi"), ownNick: "alice") == nil)
    }

    @Test func anActionKeepsItsTextWithoutTheWrapping() throws {
        let said = try #require(IncomingMessage(
            message(from: "bob", "PRIVMSG", "#rust", "\u{1}ACTION waves\u{1}"), ownNick: "alice"
        ))
        #expect(said.isAction)
        #expect(said.text == "waves")
    }

    @Test func otherRequestsBetweenProgramsAreNotIncoming() {
        #expect(IncomingMessage(message(from: "bob", "PRIVMSG", "alice", "\u{1}VERSION\u{1}"), ownNick: "alice") == nil)
    }

    @Test func aNoticeCountsOnlyInAChannel() {
        #expect(IncomingMessage(message(from: "bob", "NOTICE", "#rust", "meeting at 5"), ownNick: "alice") != nil)
        #expect(IncomingMessage(message(from: "irc.example.net", "NOTICE", "alice", "welcome"), ownNick: "alice") == nil)
    }

    @Test func whatIsNotSaidIsNotIncoming() {
        #expect(IncomingMessage(message(from: "bob", "JOIN", "#rust"), ownNick: "alice") == nil)
        #expect(IncomingMessage(message(from: "bob", "PRIVMSG", "#rust"), ownNick: "alice") == nil)
        let unsourced = IrcMessage(tags: [], source: nil, command: "PRIVMSG", params: ["#rust", "hi"])
        #expect(IncomingMessage(unsourced, ownNick: "alice") == nil)
    }

    @Test func coloursAndOtherFormattingAreRemoved() throws {
        let said = try #require(IncomingMessage(
            message(from: "bob", "PRIVMSG", "#rust", "\u{2}bold\u{2} \u{3}4,12red\u{3} \u{1F}plain\u{F}"),
            ownNick: "alice"
        ))
        #expect(said.text == "bold red plain")
    }

    @Test func whatANotificationShowsIsOneLine() {
        // In the order it was written, too.
        #expect(IncomingMessage.plain("one\u{2028}two \u{202E}three") == "one two three")
    }

    @Test func aColourCodeTakesAtMostTwoDigitsEachSide() {
        #expect(IncomingMessage.plain("\u{3}123") == "3")
        #expect(IncomingMessage.plain("\u{3}1,234") == "4")
        #expect(IncomingMessage.plain("\u{3},5") == ",5")
        #expect(IncomingMessage.plain("3 + 4") == "3 + 4")
    }

    @Test func ourNicknameInTheTextIsAMention() {
        #expect(IncomingMessage.mentions("alice", in: "alice: ping"))
        #expect(IncomingMessage.mentions("alice", in: "hey ALICE!"))
        #expect(IncomingMessage.mentions("alice", in: "こんにちはaliceさん"))
        #expect(!IncomingMessage.mentions("alice", in: "malice"))
        #expect(!IncomingMessage.mentions("alice", in: "alice2 said so"))
        #expect(!IncomingMessage.mentions("al", in: "also"))
        #expect(!IncomingMessage.mentions("", in: "anything"))
    }

    @Test func aMentionInAChannelIsMarked() throws {
        let said = try #require(IncomingMessage(message(from: "bob", "PRIVMSG", "#rust", "alice: ping"), ownNick: "Alice"))
        #expect(said.mentionsUs)
    }

    @Test func theTimeTheServerGivesIsRead() throws {
        let withFraction = try #require(IncomingMessage(
            message(from: "bob", "PRIVMSG", "#rust", "hi", time: "2026-01-01T00:00:01.500Z"), ownNick: "alice"
        ))
        #expect(withFraction.sentAt == Date(timeIntervalSince1970: 1_767_225_601.5))
        let whole = try #require(IncomingMessage(
            message(from: "bob", "PRIVMSG", "#rust", "hi", time: "2026-01-01T00:00:01Z"), ownNick: "alice"
        ))
        #expect(whole.sentAt == Date(timeIntervalSince1970: 1_767_225_601))
        let broken = try #require(IncomingMessage(
            message(from: "bob", "PRIVMSG", "#rust", "hi", time: "yesterday"), ownNick: "alice"
        ))
        #expect(broken.sentAt == nil)
    }
}
