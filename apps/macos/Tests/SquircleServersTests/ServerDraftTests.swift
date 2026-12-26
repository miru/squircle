import Foundation
import SquircleServers
import Testing

@Suite struct ServerDraftTests {
    private func filled() -> ServerDraft {
        var draft = ServerDraft()
        draft.host = "irc.example.net"
        draft.nick = "alice"
        return draft
    }

    @Test func startsWithTlsOnItsUsualPort() {
        let draft = ServerDraft()
        #expect(draft.useTls)
        #expect(draft.port == "6697")
        #expect(draft.id == nil)
        // Nothing can be saved until a server and a nickname are given.
        #expect(draft.profile() == nil)
    }

    @Test func buildsAProfileFromWhatWasTyped() throws {
        var draft = ServerDraft()
        draft.name = " Cafe "
        draft.host = " irc.example.net "
        draft.nick = " alice "
        draft.altNicks = "alice_, alice2"
        draft.username = " al "
        draft.realname = " Alice Liddell "
        draft.channels = " #rust,#swift  #go "
        draft.connectsAtLaunch = true
        let profile = try #require(draft.profile())
        #expect(profile.name == "Cafe")
        #expect(profile.host == "irc.example.net")
        #expect(profile.port == 6697)
        #expect(profile.useTls)
        #expect(profile.nick == "alice")
        #expect(profile.altNicks == ["alice_", "alice2"])
        #expect(profile.username == "al")
        #expect(profile.realname == "Alice Liddell")
        #expect(profile.channels == ["#rust", "#swift", "#go"])
        #expect(profile.connectsAtLaunch)
    }

    @Test func refusesWhatCannotBeAnAddressOrANickname() {
        var draft = filled()
        for port in ["", "0", "65536", "-1", "irc", "66 97", "+80"] {
            draft.port = port
            #expect(draft.profile() == nil, "\(port)")
        }
        draft.port = "6667"
        draft.useTls = false
        #expect(draft.profile()?.port == 6667)
        #expect(draft.profile()?.useTls == false)

        for host in ["  ", "irc example net"] {
            draft.host = host
            #expect(draft.profile() == nil, "\(host)")
        }
        draft.host = "irc.example.net"
        for nick in ["", "alice liddell"] {
            draft.nick = nick
            #expect(draft.profile() == nil, "\(nick)")
        }
    }

    @Test func choosingHowToSendAlsoChoosesHowToReadWhileTheyAreTheSame() {
        var draft = ServerDraft()
        draft.sendEncoding = .iso2022jp
        #expect(draft.receiveEncoding == .iso2022jp)
        draft.sendEncoding = .utf8
        #expect(draft.receiveEncoding == .utf8)

        // Once they differ, each keeps what was chosen for it.
        draft.receiveEncoding = .iso2022jp
        draft.sendEncoding = .shiftJis
        #expect(draft.receiveEncoding == .iso2022jp)
        #expect(draft.profile() == nil)

        draft.host = "irc.example.net"
        draft.nick = "alice"
        #expect(draft.profile()?.sendEncoding == .shiftJis)
        #expect(draft.profile()?.receiveEncoding == .iso2022jp)
    }

    @Test func changingASavedServerKeepsWhatItIs() throws {
        let saved = ServerProfile(
            name: "Cafe",
            host: "irc.example.net",
            port: 6667,
            useTls: false,
            nick: "alice",
            altNicks: ["alice_", "alice2"],
            username: "al",
            realname: "Alice",
            sendEncoding: .iso2022jp,
            receiveEncoding: .shiftJis,
            channels: ["#rust", "#swift"],
            connectsAtLaunch: true
        )
        var draft = ServerDraft(editing: saved)
        #expect(draft.id == saved.id)
        #expect(draft.port == "6667")
        #expect(draft.altNicks == "alice_ alice2")
        #expect(draft.channels == "#rust #swift")
        // Untouched, it is the same server again, encodings included.
        #expect(draft.profile() == saved)

        draft.nick = "alicia"
        let changed = try #require(draft.profile())
        #expect(changed.id == saved.id)
        #expect(changed.nick == "alicia")
    }

    @Test func reconnectingIsOnUntilSwitchedOff() throws {
        var draft = ServerDraft()
        draft.host = "irc.example.net"
        draft.nick = "alice"
        #expect(draft.reconnects)
        #expect(try #require(draft.profile()).reconnects)

        draft.reconnects = false
        #expect(try #require(draft.profile()).reconnects == false)

        // A saved choice comes back into the form.
        let saved = ServerProfile(host: "irc.example.net", nick: "alice", reconnects: false)
        #expect(ServerDraft(editing: saved).reconnects == false)
        #expect(ServerDraft(editing: saved).profile() == saved)
    }

    @Test func aNewServerGetsAnIdentifierOfItsOwn() throws {
        let first = try #require(filled().profile())
        let second = try #require(filled().profile())
        #expect(first.id != second.id)
    }

    @Test func savingTwiceFromOneFormIsTheSameServer() throws {
        // When saving fails half way and the user tries again, the second
        // try must not add the server a second time.
        var draft = filled()
        let first = try #require(draft.profile())
        draft.realname = "Alice"
        let second = try #require(draft.profile())
        #expect(first.id == second.id)
    }

    @Test func thePasswordIsLeftAloneUnlessOneIsTypedOrRemoved() {
        var draft = filled()
        #expect(draft.passwordChange == .keep)

        // As typed: spaces can be part of a password.
        draft.password = " alice/cafe:pass word "
        #expect(draft.passwordChange == .set(" alice/cafe:pass word "))

        draft.forgetsPassword = true
        #expect(draft.passwordChange == .remove)
    }
}
