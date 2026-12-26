import SquircleCore
import SquircleSession
import SquircleTestSupport
import Testing

/// The model against the real core, talking to a stand-in server on this
/// machine. Nothing leaves the machine.
@Test @MainActor
func theRealCoreConnectsJoinsSendsAndQuits() async throws {
    let server = try StandInServer(welcomeNick: "alice")
    let model = ConnectionModel()
    model.connect(settings: settings(port: server.port), joining: ["#rust"])

    #expect(await waitUntil { model.phase == .registered(nick: "alice") })
    // The stand-in never confirms the JOIN, so choose where to speak by
    // hand, the way a user would open a conversation.
    model.openConversation(with: "#rust")
    #expect(model.selected.name == "#rust")

    model.submit("hello from the app")
    model.disconnect()

    #expect(await waitUntil {
        if case .disconnected = model.phase { return true }
        return false
    })
    #expect(await waitUntil { server.isFinished })

    let sent = server.lines
    #expect(sent.contains("NICK alice"))
    #expect(sent.contains("JOIN #rust"))
    #expect(sent.contains("PRIVMSG #rust :hello from the app"))
    #expect(sent.last?.hasPrefix("QUIT") == true)
    #expect(model.buffers.first?.lines.map(\.text).contains("Welcome") == true)
}
