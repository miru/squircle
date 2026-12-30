import SquircleCore
import SquircleSession
import Testing

/// Going back to what was typed before.
@Suite struct InputHistoryTests {
    @Test func olderAndNewerLinesComeInTurn() {
        var history = InputHistory()
        #expect(history.older(than: "") == nil)
        history.add("one")
        history.add("two")
        #expect(history.older(than: "unsent") == "two")
        #expect(history.older(than: "two") == "one")
        #expect(history.older(than: "one") == nil)
        #expect(history.newer() == "two")
        // What was being typed is not lost.
        #expect(history.newer() == "unsent")
        #expect(history.newer() == nil)
    }

    @Test func sendingStartsFromTheNewestAgain() {
        var history = InputHistory()
        history.add("one")
        history.add("two")
        _ = history.older(than: "")
        _ = history.older(than: "")
        history.add("three")
        #expect(history.older(than: "") == "three")
        #expect(history.older(than: "") == "two")
    }

    @Test func theSameLineTwiceInARowIsKeptOnceAndNothingIsNotKept() {
        var history = InputHistory()
        history.add("one")
        history.add("one")
        history.add("  ")
        #expect(history.older(than: "") == "one")
        #expect(history.older(than: "") == nil)
    }

    @Test func onlySoManyAreKept() {
        var history = InputHistory(linesKept: 2)
        for line in ["one", "two", "three"] { history.add(line) }
        #expect(history.older(than: "") == "three")
        #expect(history.older(than: "") == "two")
        #expect(history.older(than: "") == nil)
    }
}

/// Finishing a name that was begun.
@Suite struct NameCompletionTests {
    private let names = ["carol", "Bob", "bobby", "alice", "[w]"]

    private func complete(
        _ text: String, at cursor: Int? = nil, among names: [String]? = nil, rule: NameCase = .rfc1459
    ) -> String? {
        var completion = NameCompletion()
        return completion.next(
            in: text, cursor: cursor ?? text.utf16.count, among: names ?? self.names, rule: rule
        )?.text
    }

    @Test func aNameIsFinishedAndAddressedAtTheStart() {
        #expect(complete("ca") == "carol: ")
        #expect(complete("hello ca") == "hello carol ")
        #expect(complete("/kick ca") == "/kick carol ")
        #expect(complete("zz") == nil)
        #expect(complete("") == nil)
        #expect(complete("hello ") == nil)
    }

    @Test func theServersRuleDecidesWhatMatches() {
        #expect(complete("CAR") == "carol: ")
        #expect(complete("{W") == "[w]: ")
        #expect(complete("{W", rule: .ascii) == nil)
    }

    @Test func pressingAgainGoesThroughThemAndAround() {
        var completion = NameCompletion()
        let first = completion.next(in: "bo", cursor: 2, among: names)
        #expect(first?.text == "Bob: ")
        #expect(first?.cursor == 5)
        let second = completion.next(in: "Bob: ", cursor: 5, among: names)
        #expect(second?.text == "bobby: ")
        let third = completion.next(in: "bobby: ", cursor: 7, among: names)
        #expect(third?.text == "Bob: ")
        // Typing on starts anew.
        #expect(completion.next(in: "Bob: ca", cursor: 7, among: names)?.text == "Bob: carol ")
    }

    @Test func theRestOfTheLineStays() {
        #expect(complete("ask ca about it", at: 6) == "ask carol about it")
        #expect(complete("こんにちは ca", at: 8) == "こんにちは carol ")
        #expect(complete("😀 ca", at: 5) == "😀 carol ")
    }

    @Test func aChannelIsNotAddressed() {
        #expect(complete("#ru", among: ["#rust"]) == "#rust ")
    }

    /// Names come from the server.
    @Test func whatIsNoNameIsNotOffered() {
        for bad in ["ca rol", "ca\u{7}", "ca,b", ""] {
            #expect(complete("ca", among: [bad]) == nil)
        }
        #expect(complete("/q", among: ["/quit"]) == nil)
    }

    @Test func aCursorOutsideTheTextFindsNothing() {
        #expect(complete("ca", at: 99) == nil)
        #expect(complete("ca", at: -1) == nil)
        // Between the halves of an emoji.
        #expect(complete("😀", at: 1) == nil)
    }
}
