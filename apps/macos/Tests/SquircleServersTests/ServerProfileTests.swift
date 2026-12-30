import Foundation
import SquircleCore
import SquircleServers
import Testing

@Suite struct ServerProfileTests {
    @Test func aProfileBecomesTheSettingsToConnectWith() {
        let profile = ServerProfile(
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
            channels: ["#rust"]
        )
        let settings = profile.settings(serverPassword: " alice/cafe:pass word ")
        #expect(settings.host == "irc.example.net")
        #expect(settings.port == 6667)
        #expect(settings.useTls == false)
        #expect(settings.nick == "alice")
        #expect(settings.altNicks == ["alice_", "alice2"])
        #expect(settings.username == "al")
        #expect(settings.realname == "Alice")
        // A password is passed on as it is: spaces can be part of it.
        #expect(settings.serverPassword == " alice/cafe:pass word ")
        #expect(settings.account == nil)
        #expect(settings.sendEncoding == "ISO-2022-JP")
        #expect(settings.receiveEncoding == "Shift_JIS")
    }

    @Test func noPasswordAndUtf8AreLeftForTheCoreToFillIn() {
        let profile = ServerProfile(host: "irc.example.net", nick: "alice")
        for password in [nil, ""] as [String?] {
            let settings = profile.settings(serverPassword: password)
            #expect(settings.serverPassword == nil)
            #expect(settings.sendEncoding == nil)
            #expect(settings.receiveEncoding == nil)
            #expect(settings.port == 6697)
            #expect(settings.useTls)
        }
    }

    @Test func aServerWithoutANameGoesByItsAddress() {
        var profile = ServerProfile(host: "irc.example.net", nick: "alice")
        #expect(profile.displayName == "irc.example.net")
        profile.name = "Cafe"
        #expect(profile.displayName == "Cafe")
    }

    @Test func whatIsWrittenCanBeReadBack() throws {
        let profile = ServerProfile(
            name: "Cafe",
            host: "irc.example.net",
            port: 6667,
            useTls: false,
            nick: "alice",
            altNicks: ["alice_"],
            username: "al",
            realname: "Alice",
            sendEncoding: .iso2022jp,
            receiveEncoding: .eucJp,
            channels: ["#rust", "#swift"],
            connectsAtLaunch: true
        )
        let data = try JSONEncoder().encode(profile)
        #expect(try JSONDecoder().decode(ServerProfile.self, from: data) == profile)
    }

    @Test func aProfileFromBeforeAFieldExistedStillLoads() throws {
        let old = """
        {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","host":"irc.example.net","nick":"alice"}
        """
        let profile = try JSONDecoder().decode(ServerProfile.self, from: Data(old.utf8))
        #expect(profile.id == UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        #expect(profile.port == 6697)
        #expect(profile.useTls)
        #expect(profile.sendEncoding == .utf8)
        #expect(profile.receiveEncoding == .utf8)
        #expect(profile.channels.isEmpty)
        #expect(profile.connectsAtLaunch == false)
        // A server saved before reconnecting existed is reconnected to.
        #expect(profile.reconnects)
    }

    @Test func aServerIsReconnectedToUnlessToldOtherwise() {
        var profile = ServerProfile(host: "irc.example.net", nick: "alice")
        #expect(profile.reconnects)
        #expect(profile.settings(serverPassword: nil).reconnect)

        profile.reconnects = false
        #expect(profile.settings(serverPassword: nil).reconnect == false)
    }

    @Test func theChoiceNotToReconnectIsSaved() throws {
        let profile = ServerProfile(host: "irc.example.net", nick: "alice", reconnects: false)
        let data = try JSONEncoder().encode(profile)
        let read = try JSONDecoder().decode(ServerProfile.self, from: data)
        #expect(read.reconnects == false)
        #expect(read == profile)
    }

    @Test func anEncodingThisVersionDoesNotKnowIsReadAsUtf8() throws {
        let newer = """
        {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","host":"irc.example.net","nick":"alice",
         "sendEncoding":"KOI8-R","receiveEncoding":"ISO-2022-JP"}
        """
        let profile = try JSONDecoder().decode(ServerProfile.self, from: Data(newer.utf8))
        #expect(profile.sendEncoding == .utf8)
        #expect(profile.receiveEncoding == .iso2022jp)
    }

    @Test func aProfileWithoutAnAddressIsNotAProfile() {
        let broken = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","nick":"alice"}"#
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(ServerProfile.self, from: Data(broken.utf8))
        }
    }

    @Test func everyEncodingOfferedHasAName() {
        #expect(TextEncodingChoice.allCases.map(\.name) == ["UTF-8", "ISO-2022-JP", "Shift_JIS", "EUC-JP"])
    }

    @Test func sendingAPasswordWithoutEncryptionIsOffUntilAgreedTo() throws {
        let profile = ServerProfile(host: "irc.example.net", useTls: false, nick: "alice")
        #expect(!profile.allowsUnencryptedLogin)
        #expect(!profile.settings(serverPassword: "sesame").allowPasswordWithoutTls)

        var agreed = profile
        agreed.allowsUnencryptedLogin = true
        #expect(agreed.settings(serverPassword: "sesame").allowPasswordWithoutTls)
        let read = try JSONDecoder().decode(ServerProfile.self, from: JSONEncoder().encode(agreed))
        #expect(read.allowsUnencryptedLogin)

        // A file from before the setting existed.
        let old = Data(#"{"id":"\#(profile.id.uuidString)","host":"irc.example.net","nick":"alice"}"#.utf8)
        #expect(try !JSONDecoder().decode(ServerProfile.self, from: old).allowsUnencryptedLogin)
    }
}
