import Foundation

enum Fmt {
    /// Time only, in the device's locale (e.g. 8:17 AM or 08:17).
    static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// Time, with the weekday added when it falls on a different day than `reference`.
    static func clock(_ date: Date, sameDayAs reference: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: reference) {
            return clock(date)
        }
        return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    /// A time of day given as minutes after midnight.
    static func clock(minute: Int) -> String {
        clock(date(forMinute: minute))
    }

    static func date(forMinute minute: Int, on day: Date = .now) -> Date {
        Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) ?? day
    }

    static func minute(of date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    static func minutes(_ seconds: Double?) -> String {
        guard let seconds else { return "–" }
        return "\(Int((seconds / 60).rounded())) min"
    }

    /// Weekdays in school-week order: Monday … Sunday (Calendar weekday numbers).
    static let weekdayOrder = [2, 3, 4, 5, 6, 7, 1]

    static func weekdayName(_ weekday: Int) -> String {
        let symbols = Calendar.current.weekdaySymbols
        return symbols[(weekday - 1 + 7) % 7]
    }

    static func shortWeekday(_ weekday: Int) -> String {
        let symbols = Calendar.current.shortWeekdaySymbols
        return symbols[(weekday - 1 + 7) % 7]
    }

    private static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Stable day identifier, e.g. 2026-12-01.
    static func dayKey(_ date: Date) -> String {
        dayKeyFormatter.string(from: date)
    }

    static func date(fromDayKey key: String) -> Date? {
        dayKeyFormatter.date(from: key)
    }
}
