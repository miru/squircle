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

private func route(_ message: IrcMessage) -> MessageRouter.Routed? {
    MessageRouter.route(message, ownNick: "alice")
}

private func inBuffer(
    _ name: String,
    _ text: String,
    _ kind: ChatLine.Kind = .message
) -> MessageRouter.Routed {
    MessageRouter.Routed(destination: .buffer(name), kind: kind, text: text)
}

private func onServer(_ text: String) -> MessageRouter.Routed {
    MessageRouter.Routed(destination: .server, kind: .message, text: text)
}

@Suite struct MessageRouterTests {
    @Test func tellsChannelsFromPeople() {
        for name in ["#rust", "&local", "+modeless", "!safe"] {
            #expect(MessageRouter.isChannel(name), "\(name)")
        }
        for name in ["bob", "", "NickServ", "irc.example.net"] {
            #expect(!MessageRouter.isChannel(name), "\(name)")
        }
    }

    @Test func whatIsSaidInAChannelGoesToThatChannel() {
        #expect(
            route(message(from: "bob", "PRIVMSG", "#rust", "hello"))
                == inBuffer("#rust", "<bob> hello")
        )
        #expect(
            route(message(from: "bob", "NOTICE", "#rust", "psst"))
                == inBuffer("#rust", "-bob- psst")
        )
    }

    @Test func whatIsSaidToUsGoesToAConversationWithThatPerson() {
        #expect(
            route(message(from: "bob", "PRIVMSG", "alice", "are you there?"))
                == inBuffer("bob", "<bob> are you there?")
        )
        // Our own words, played back by a bouncer, belong to the same
        // conversation, which is named after the other person.
        #expect(
            route(message(from: "Alice", "PRIVMSG", "bob", "yes"))
                == inBuffer("bob", "<Alice> yes")
        )
    }

    @Test func noticesToUsStayOnTheServerPage() {
        #expect(
            route(message(from: "NickServ", "NOTICE", "alice", "This nickname is registered."))
                == onServer("-NickServ- This nickname is registered.")
        )
        #expect(
            route(message(from: "irc.example.net", "NOTICE", "*", "*** Looking up your hostname"))
                == onServer("-irc.example.net- *** Looking up your hostname")
        )
    }

    @Test func actionsReadAsActions() {
        #expect(
            route(message(from: "bob", "PRIVMSG", "#rust", "\u{1}ACTION waves\u{1}"))
                == inBuffer("#rust", "* bob waves")
        )
        // Some clients leave out the closing mark.
        #expect(
            route(message(from: "bob", "PRIVMSG", "#rust", "\u{1}ACTION waves"))
                == inBuffer("#rust", "* bob waves")
        )
    }

    @Test func comingsAndGoingsGoToTheirChannel() {
        #expect(route(message(from: "bob", "JOIN", "#rust")) == inBuffer("#rust", "bob joined", .event))
        #expect(route(message(from: "bob", "PART", "#rust")) == inBuffer("#rust", "bob left", .event))
        #expect(
            route(message(from: "bob", "PART", "#rust", "bye"))
                == inBuffer("#rust", "bob left (bye)", .event)
        )
        #expect(
            route(message(from: "bob", "KICK", "#rust", "carol", "enough"))
                == inBuffer("#rust", "bob removed carol (enough)", .event)
        )
        #expect(
            route(message(from: "bob", "KICK", "#rust", "carol"))
                == inBuffer("#rust", "bob removed carol", .event)
        )
    }

    @Test func topicsAndModesGoToTheirChannel() {
        #expect(
            route(message(from: "bob", "TOPIC", "#rust", "Fearless concurrency"))
                == inBuffer("#rust", "bob set the topic: Fearless concurrency", .event)
        )
        #expect(
            route(message(from: "bob", "TOPIC", "#rust", ""))
                == inBuffer("#rust", "bob cleared the topic", .event)
        )
        #expect(
            route(message(from: "srv", "332", "alice", "#rust", "Fearless concurrency"))
                == inBuffer("#rust", "Topic: Fearless concurrency", .event)
        )
        #expect(
            route(message(from: "bob", "MODE", "#rust", "+o", "carol"))
                == inBuffer("#rust", "bob set mode +o carol", .event)
        )
        // A mode on ourselves is not about a channel.
        #expect(
            route(message(from: "alice", "MODE", "alice", "+i"))
                == onServer("alice MODE alice +i")
        )
    }

    @Test func numericRepliesGoToTheServerPageWithoutOurNickname() {
        #expect(route(message(from: "srv", "001", "alice", "Welcome")) == onServer("Welcome"))
        #expect(
            route(message(from: "srv", "464", "alice", "Password required"))
                == onServer("Password required")
        )
    }

    @Test func whatIsNotWorthALineIsLeftOut() {
        // Keep-alive.
        #expect(route(message("PING", "x")) == nil)
        #expect(route(message(from: "srv", "PONG", "srv", "x")) == nil)
        // The list of names: who is in a channel is not shown as text.
        #expect(route(message(from: "srv", "353", "alice", "=", "#rust", "alice @bob")) == nil)
        #expect(route(message(from: "srv", "366", "alice", "#rust", "End of /NAMES list.")) == nil)
        // People leaving the network or changing names: there is no
        // telling yet which channels they were in.
        #expect(route(message(from: "bob", "QUIT", "gone")) == nil)
        #expect(route(message(from: "bob", "NICK", "robert")) == nil)
    }

    @Test func anythingElseIsShownOnTheServerPageAsItCame() {
        #expect(route(message("ERROR", "Closing link")) == onServer("ERROR Closing link"))
        #expect(
            route(message(from: "bob", "INVITE", "alice", "#rust"))
                == onServer("bob INVITE alice #rust")
        )
        // A message that lacks what its kind needs is still shown.
        #expect(route(message(from: "bob", "PRIVMSG", "#rust")) == onServer("bob PRIVMSG #rust"))
        #expect(route(message("JOIN", "#rust")) == onServer("JOIN #rust"))
    }
}
