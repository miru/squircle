import SquircleCore
import SquircleSession
import Testing

@Suite struct ConnectionDraftTests {
    @Test func startsWithTlsOnItsUsualPort() {
        let draft = ConnectionDraft()
        #expect(draft.useTls)
        #expect(draft.port == "6697")
        // Nothing can be opened until a server and a nickname are given.
        #expect(draft.settings() == nil)
    }

    @Test func buildsSettingsFromWhatWasTyped() throws {
        var draft = ConnectionDraft()
        draft.host = " irc.example.net "
        draft.nick = " alice "
        draft.channel = " #rust "
        let settings = try #require(draft.settings())
        #expect(settings.host == "irc.example.net")
        #expect(settings.port == 6697)
        #expect(settings.useTls)
        #expect(settings.nick == "alice")
        #expect(settings.altNicks.isEmpty)
        #expect(settings.serverPassword == nil)
        #expect(settings.account == nil)
        #expect(settings.legacyEncoding == nil)
        #expect(draft.channelToJoin == "#rust")
    }

    @Test func refusesWhatCannotBeAnAddress() {
        var draft = ConnectionDraft()
        draft.host = "irc.example.net"
        draft.nick = "alice"
        for port in ["", "0", "65536", "-1", "irc", "66 97"] {
            draft.port = port
            #expect(draft.settings() == nil, "\(port)")
        }
        draft.port = "6667"
        draft.useTls = false
        let settings = draft.settings()
        #expect(settings?.port == 6667)
        #expect(settings?.useTls == false)

        draft.host = "  "
        #expect(draft.settings() == nil)
        draft.host = "irc.example.net"
        draft.nick = ""
        #expect(draft.settings() == nil)
    }

    @Test func theServerPasswordIsPassedOnAsTyped() throws {
        var draft = ConnectionDraft()
        draft.host = "irc.example.net"
        draft.nick = "alice"
        #expect(draft.settings()?.serverPassword == nil)

        // A password is never trimmed or changed: spaces can be part of it.
        draft.serverPassword = " alice/libera:pass word "
        let settings = try #require(draft.settings())
        #expect(settings.serverPassword == " alice/libera:pass word ")
    }

    @Test func anEmptyChannelMeansJoinNothing() {
        var draft = ConnectionDraft()
        #expect(draft.channelToJoin == nil)
        draft.channel = "   "
        #expect(draft.channelToJoin == nil)
    }
}
