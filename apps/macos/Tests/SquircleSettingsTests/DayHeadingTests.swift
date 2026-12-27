import Foundation
import SquircleSettings
import Testing

/// 2026-12-26 16:00:00 UTC: Saturday there, Sunday the 27th in Tokyo.
private let time = Date(timeIntervalSince1970: 1_798_243_200 + 16 * 3600)

private func calendar(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

@Suite struct DayHeadingTests {
    @Test func theDayIsNamedInTheLanguageOfTheApp() {
        let english = Strings(language: .english).dayHeading(for: time, calendar: calendar("UTC"))
        #expect(english.contains("Saturday"))
        #expect(english.contains("December"))
        #expect(english.contains("26"))
        #expect(english.contains("2026"))

        let japanese = Strings(language: .japanese).dayHeading(for: time, calendar: calendar("UTC"))
        #expect(japanese.contains("2026年12月26日"))
        #expect(japanese.contains("土曜日"))
    }

    @Test func theDayIsTheOneInTheUsersTimeZone() {
        let japanese = Strings(language: .japanese)
            .dayHeading(for: time, calendar: calendar("Asia/Tokyo"))
        #expect(japanese.contains("2026年12月27日"))
        #expect(japanese.contains("日曜日"))
    }

    @Test func theFullTimeHasTheDayAndTheSeconds() {
        let at = time.addingTimeInterval(2 * 60 + 3)
        let japanese = Strings(language: .japanese)
            .fullTime(for: at, calendar: calendar("Asia/Tokyo"))
        #expect(japanese.contains("2026年12月27日"))
        #expect(japanese.contains("1:02:03"))

        let english = Strings(language: .english).fullTime(for: at, calendar: calendar("UTC"))
        #expect(english.contains("December 26, 2026"))
        #expect(english.contains("4:02:03"))
    }
}
