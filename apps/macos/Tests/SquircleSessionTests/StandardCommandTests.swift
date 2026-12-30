import Testing
@testable import SquircleSession

/// The commands that IRC programs have in common, written the way
/// RFC 2812 says they go to a server: free text is the last parameter, and
/// it keeps its spaces.
@Suite struct StandardCommandTests {
    private func raw(_ input: String, on target: String = "#rust") -> String? {
        guard case .raw(let line) = InputParser.parse(input, target: target) else { return nil }
        return line
    }

    private func usage(_ input: String, on target: String = "#rust") -> String? {
        guard case .usage(let text) = InputParser.parse(input, target: target) else { return nil }
        return text
    }

    // RFC 2812, 3.2.4: TOPIC <channel> [ <topic> ]
    @Test func aTopicKeepsAllItsWords() {
        #expect(raw("/topic #rust Welcome to the channel", on: "") == "TOPIC #rust :Welcome to the channel")
        #expect(raw("/topic Welcome all") == "TOPIC #rust :Welcome all")
        #expect(raw("/TOPIC   spaced   out  ") == "TOPIC #rust :spaced   out")
        // Text that starts with a colon is still text.
        #expect(raw("/topic :) is the mood") == "TOPIC #rust ::) is the mood")
    }

    @Test func aTopicWithoutWordsAsksWhatItIs() {
        #expect(raw("/topic") == "TOPIC #rust")
        #expect(raw("/topic #other") == "TOPIC #other")
    }

    @Test func aTopicNeedsAChannel() {
        #expect(usage("/topic hello", on: "") == "/topic [#channel] [topic]")
        #expect(usage("/topic hello", on: "bob") == "/topic [#channel] [topic]")
        #expect(usage("/topic", on: "") == "/topic [#channel] [topic]")
    }

    // RFC 2812, 3.2.2: PART <channel> *( "," <channel> ) [ <Part Message> ]
    @Test func leavingAChannelCanGiveAReason() {
        #expect(raw("/part") == "PART #rust")
        #expect(raw("/part see you later") == "PART #rust :see you later")
        #expect(raw("/part #a,#b bye for now") == "PART #a,#b :bye for now")
        #expect(raw("/part #other", on: "") == "PART #other")
        #expect(usage("/part", on: "") == "/part [#channel] [reason]")
        #expect(usage("/part bye", on: "bob") == "/part [#channel] [reason]")
    }

    // RFC 2812, 3.2.8: KICK <channel> <user> [<comment>]
    @Test func removingSomebodyCanGiveAReason() {
        #expect(raw("/kick bob") == "KICK #rust bob")
        #expect(raw("/kick bob being rude again") == "KICK #rust bob :being rude again")
        #expect(raw("/kick #other bob spam", on: "") == "KICK #other bob :spam")
        #expect(usage("/kick") == "/kick [#channel] <nickname> [reason]")
        #expect(usage("/kick #other") == "/kick [#channel] <nickname> [reason]")
        #expect(usage("/kick bob", on: "") == "/kick [#channel] <nickname> [reason]")
    }

    // RFC 2812, 3.1.7: QUIT [ <Quit Message> ]
    @Test func quittingCanGiveAReason() {
        #expect(raw("/quit") == "QUIT")
        #expect(raw("/quit gone to lunch", on: "") == "QUIT :gone to lunch")
    }

    // RFC 2812, 4.1: AWAY [ <text> ]
    @Test func beingAwayCanSayWhy() {
        #expect(raw("/away") == "AWAY")
        #expect(raw("/away back in ten minutes", on: "") == "AWAY :back in ten minutes")
    }

    // RFC 2812, 3.3.2: NOTICE <msgtarget> <text>
    @Test func aNoticeKeepsAllItsWords() {
        #expect(raw("/notice bob are you there", on: "") == "NOTICE bob :are you there")
        #expect(usage("/notice bob") == "/notice <name> <message>")
        #expect(usage("/notice") == "/notice <name> <message>")
    }

    // RFC 2812, 3.2.7: INVITE <nickname> <channel>
    @Test func invitingNamesThePersonFirst() {
        #expect(raw("/invite bob") == "INVITE bob #rust")
        #expect(raw("/invite bob #other", on: "") == "INVITE bob #other")
        #expect(usage("/invite") == "/invite <nickname> [#channel]")
        #expect(usage("/invite bob", on: "") == "/invite <nickname> [#channel]")
        #expect(usage("/invite bob carol") == "/invite <nickname> [#channel]")
    }

    @Test func aLineCanBeSentExactlyAsTyped() {
        #expect(raw("/quote TOPIC #rust :one two") == "TOPIC #rust :one two")
        #expect(raw("/raw PRIVMSG #a :exactly this", on: "") == "PRIVMSG #a :exactly this")
        #expect(usage("/quote") == "/quote <line>")
        #expect(usage("/raw") == "/raw <line>")
    }

    // RFC 2812, 2.3: a client's line does not start with a prefix.
    @Test func aLineDoesNotClaimToComeFromSomebody() {
        #expect(usage("/:carol PRIVMSG #rust hello") == "/<command> [parameters]")
        #expect(usage("/quote :carol PRIVMSG #rust hello") == "/quote <line>")
    }

    @Test func otherCommandsStillGoAsTyped() {
        #expect(raw("/mode #rust +o bob") == "mode #rust +o bob")
        #expect(raw("/whois bob") == "whois bob")
    }
}
