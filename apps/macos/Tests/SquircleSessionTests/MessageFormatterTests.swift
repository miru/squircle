import SquircleCore
import SquircleSession
import Testing

private func message(
    from source: String? = nil,
    _ command: String,
    _ params: String...
) -> IrcMessage {
    IrcMessage(
        tags: [],
        source: source.map { IrcSource(name: $0, user: nil, host: nil) },
        command: command,
        params: params
    )
}

@Suite struct MessageFormatterTests {
    @Test func showsWhoSaidWhatAndWhere() {
        #expect(
            MessageFormatter.describe(message(from: "bob", "PRIVMSG", "#rust", "hello"))
                == "[#rust] <bob> hello"
        )
        #expect(
            MessageFormatter.describe(message(from: "bob", "NOTICE", "alice", "psst"))
                == "[alice] -bob- psst"
        )
    }

    @Test func showsPeopleComingAndGoing() {
        #expect(
            MessageFormatter.describe(message(from: "bob", "JOIN", "#rust"))
                == "bob joined #rust"
        )
        #expect(
            MessageFormatter.describe(message(from: "bob", "PART", "#rust"))
                == "bob left #rust"
        )
        #expect(
            MessageFormatter.describe(message(from: "bob", "PART", "#rust", "bye"))
                == "bob left #rust (bye)"
        )
        #expect(
            MessageFormatter.describe(message(from: "bob", "QUIT", "gone"))
                == "bob quit (gone)"
        )
        #expect(MessageFormatter.describe(message(from: "bob", "QUIT")) == "bob quit")
        #expect(
            MessageFormatter.describe(message(from: "bob", "NICK", "robert"))
                == "bob is now robert"
        )
    }

    @Test func numericRepliesDropOurOwnNickname() {
        #expect(
            MessageFormatter.describe(message(from: "srv", "001", "alice", "Welcome"))
                == "Welcome"
        )
        #expect(
            MessageFormatter.describe(
                message(from: "srv", "332", "alice", "#rust", "Fearless concurrency")
            ) == "#rust Fearless concurrency"
        )
    }

    @Test func keepAliveIsNotShown() {
        #expect(MessageFormatter.describe(message("PING", "x")) == nil)
        #expect(MessageFormatter.describe(message(from: "srv", "PONG", "srv", "x")) == nil)
    }

    @Test func anythingElseIsShownAsItCame() {
        #expect(
            MessageFormatter.describe(message(from: "bob", "MODE", "#rust", "+o", "carol"))
                == "bob MODE #rust +o carol"
        )
        #expect(MessageFormatter.describe(message("ERROR", "Closing link")) == "ERROR Closing link")
        // A message that lacks what its kind needs is still shown.
        #expect(MessageFormatter.describe(message(from: "bob", "PRIVMSG", "#rust")) == "bob PRIVMSG #rust")
        #expect(MessageFormatter.describe(message("JOIN", "#rust")) == "JOIN #rust")
    }
}
