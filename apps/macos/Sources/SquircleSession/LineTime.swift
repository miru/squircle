import Foundation

/// How the time of a line is shown beside it.
public enum LineTime {
    /// Hours and minutes on the user's clock, always as `09:05`.
    public static func clock(_ time: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        func twoDigits(_ value: Int?) -> String {
            let digits = String(value ?? 0)
            return digits.count < 2 ? "0" + digits : digits
        }
        return twoDigits(parts.hour) + ":" + twoDigits(parts.minute)
    }

    /// Whether a line is on another day of the user's calendar than the
    /// line above it, so that the day is worth naming between them. The
    /// first line of a page always is. An older day after a newer one
    /// counts too: a bouncer plays back yesterday's words after today's
    /// lines about connecting.
    public static func startsDay(
        _ time: Date, after previous: Date?, calendar: Calendar = .current
    ) -> Bool {
        guard let previous else { return true }
        return !calendar.isDate(time, inSameDayAs: previous)
    }
}
