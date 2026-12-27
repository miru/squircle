import Foundation
import SquircleCore
import SquircleSession
import SquircleTestSupport
import Testing

/// 2026-12-26 00:00:00 UTC, in seconds since 1970.
private let midnightUTC = 1_798_243_200.0

private func calendar(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

/// A clock that tests set.
private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var time: Date

    init(_ time: Date) { self.time = time }

    var now: Date {
        get { lock.withLock { time } }
        set { lock.withLock { time = newValue } }
    }
}

private func said(_ text: String, in channel: String, at time: String?) -> ConnectionEvent {
    .received(message: IrcMessage(
        tags: time.map { [IrcTag(key: "time", value: $0)] } ?? [],
        source: IrcSource(name: "bob", user: nil, host: nil),
        command: "PRIVMSG",
        params: [channel, text]
    ))
}

@Suite struct LineTimeTests {
    @Test func theClockShowsHoursAndMinutesInTheUsersTimeZone() {
        // 01:02:03 UTC is 10:02 in Tokyo.
        let time = Date(timeIntervalSince1970: midnightUTC + 3723)
        #expect(LineTime.clock(time, calendar: calendar("Asia/Tokyo")) == "10:02")
        #expect(LineTime.clock(time, calendar: calendar("UTC")) == "01:02")
    }

    @Test func hoursAndMinutesAlwaysHaveTwoDigits() {
        let time = Date(timeIntervalSince1970: midnightUTC + 5 * 60)
        #expect(LineTime.clock(time, calendar: calendar("UTC")) == "00:05")
        #expect(LineTime.clock(time, calendar: calendar("Asia/Tokyo")) == "09:05")
    }

    @Test func theFirstLineOfAPageStartsADay() {
        let time = Date(timeIntervalSince1970: midnightUTC)
        #expect(LineTime.startsDay(time, after: nil, calendar: calendar("UTC")))
    }

    @Test func aLineOnTheSameDayDoesNotStartOne() {
        let morning = Date(timeIntervalSince1970: midnightUTC + 3600)
        let evening = Date(timeIntervalSince1970: midnightUTC + 23 * 3600)
        #expect(!LineTime.startsDay(evening, after: morning, calendar: calendar("UTC")))
    }

    @Test func theDayIsTheUsersNotTheServers() {
        // 14:00 and 16:00 UTC are one day in UTC and two in Tokyo, where
        // they are 23:00 and 01:00.
        let before = Date(timeIntervalSince1970: midnightUTC + 14 * 3600)
        let after = Date(timeIntervalSince1970: midnightUTC + 16 * 3600)
        #expect(!LineTime.startsDay(after, after: before, calendar: calendar("UTC")))
        #expect(LineTime.startsDay(after, after: before, calendar: calendar("Asia/Tokyo")))
    }

    @Test func anOlderDayAfterANewerOneStartsADayToo() {
        // What a bouncer plays back comes after today's lines.
        let today = Date(timeIntervalSince1970: midnightUTC + 30 * 3600)
        let yesterday = Date(timeIntervalSince1970: midnightUTC + 3600)
        #expect(LineTime.startsDay(yesterday, after: today, calendar: calendar("UTC")))
    }
}

@Suite @MainActor struct LineTimestampTests {
    /// A model welcomed as `alice`, whose clock the test holds.
    private func welcomed(at time: Date) -> (ConnectionModel, Clock) {
        let clock = Clock(time)
        let model = ConnectionModel(open: { _, _ in FakeConnection() }, now: { clock.now })
        model.connect(settings: settings(), joining: [])
        model.onEvent(event: .registered(nick: "alice"))
        return (model, clock)
    }

    @Test func aLineWithoutATimeOfItsOwnTakesTheTimeItArrived() async {
        let arrival = Date(timeIntervalSince1970: midnightUTC + 100)
        let (model, _) = welcomed(at: arrival)
        model.onEvent(event: said("hello", in: "#rust", at: nil))
        #expect(await waitUntil(seconds: 3) { model.buffer(named: "#rust") != nil })

        #expect(model.buffer(named: "#rust")?.lines.last?.time == arrival)
    }

    @Test func aLineTheServerDatesKeepsThatTime() async {
        // Played back a day and more after it was said.
        let (model, _) = welcomed(at: Date(timeIntervalSince1970: midnightUTC + 30 * 3600))
        model.onEvent(event: said("earlier", in: "#rust", at: "2026-12-26T01:02:03.500Z"))
        #expect(await waitUntil(seconds: 3) { model.buffer(named: "#rust") != nil })

        let time = model.buffer(named: "#rust")?.lines.last?.time
        #expect(abs((time?.timeIntervalSince1970 ?? 0) - (midnightUTC + 3723.5)) < 0.01)
    }

    @Test func aTimeAheadOfOurClockIsNotBelieved() async {
        let arrival = Date(timeIntervalSince1970: midnightUTC + 100)
        let (model, _) = welcomed(at: arrival)
        model.onEvent(event: said("soon", in: "#rust", at: "2026-12-26T05:00:00.000Z"))
        #expect(await waitUntil(seconds: 3) { model.buffer(named: "#rust") != nil })

        #expect(model.buffer(named: "#rust")?.lines.last?.time == arrival)
    }

    @Test func aTimeThatCannotBeReadCountsAsNone() async {
        let arrival = Date(timeIntervalSince1970: midnightUTC + 100)
        let (model, _) = welcomed(at: arrival)
        model.onEvent(event: said("hm", in: "#rust", at: "yesterday"))
        #expect(await waitUntil(seconds: 3) { model.buffer(named: "#rust") != nil })

        #expect(model.buffer(named: "#rust")?.lines.last?.time == arrival)
    }

    @Test func ourOwnWordsAndTheAppsOwnLinesTakeTheTimeNow() {
        let start = Date(timeIntervalSince1970: midnightUTC + 100)
        let (model, clock) = welcomed(at: start)
        #expect(model.buffers.first?.lines.allSatisfy { $0.time == start } == true)

        let later = start.addingTimeInterval(60)
        clock.now = later
        model.openConversation(with: "#rust")
        model.submit("hello all")
        #expect(model.buffer(named: "#rust")?.lines.last?.text == "<alice> hello all")
        #expect(model.buffer(named: "#rust")?.lines.last?.time == later)
    }
}
