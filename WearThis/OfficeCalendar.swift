import Foundation

struct CalendarDay: Codable, Hashable, Comparable, Identifiable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ro_RO")
        calendar.timeZone = .autoupdatingCurrent
        calendar.firstWeekday = 2
        return calendar
    }

    static var today: CalendarDay { CalendarDay(Date()) }

    init(_ date: Date) {
        let components = Self.calendar.dateComponents([.year, .month, .day], from: date)
        year = components.year ?? 2001
        month = components.month ?? 1
        day = components.day ?? 1
    }

    var id: String { String(format: "%04d-%02d-%02d", year, month, day) }

    var date: Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    var weekday: Int { Self.calendar.component(.weekday, from: date) }

    var weekdayShort: String {
        date.formatted(Date.FormatStyle.dateTime.weekday(.abbreviated).locale(Locale(identifier: "ro_RO")))
    }

    var label: String {
        date.formatted(Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "ro_RO")))
    }

    var shortLabel: String {
        date.formatted(Date.FormatStyle.dateTime.day().month(.abbreviated).locale(Locale(identifier: "ro_RO")))
    }

    var historyLabel: String {
        date.formatted(Date.FormatStyle.dateTime.day().month(.wide).year().locale(Locale(identifier: "ro_RO")))
    }

    var weekStart: CalendarDay {
        CalendarDay(Self.calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date)
    }

    func adding(_ days: Int) -> CalendarDay {
        CalendarDay(Self.calendar.date(byAdding: .day, value: days, to: date) ?? date)
    }

    func time(hour: Int, minute: Int) -> Date {
        Self.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
    }

    static func < (lhs: CalendarDay, rhs: CalendarDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

struct OfficeSchedule: Codable, Equatable, Sendable {
    var weekdays: Set<Int> = []
    var hour = 7
    var minute = 30

    var timeLabel: String {
        String(format: "%02d:%02d", hour, minute)
    }
}

struct PlannedLook: Codable, Equatable, Identifiable, Sendable {
    let day: CalendarDay
    var selection: OutfitSelection
    var recurring = false

    var id: CalendarDay { day }
}
