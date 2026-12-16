import Foundation

/// The three ways the family calendar can be read: one day, one week, or a
/// month grid. Weeks begin on Sunday, like the wall chart (§7.2).
public enum CalendarSpan: String, CaseIterable, Identifiable, Sendable {
    case day, week, month

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        }
    }
}

/// Pure date maths for the calendar screen, kept out of the views so it can be
/// tested and reused (the widget and Watch will want the same week).
public enum CalendarRange {
    /// A Gregorian calendar in the device's time zone and locale, but with the
    /// week fixed to start on Sunday whatever the region says (§7.2).
    public static func sundayCalendar(base: Calendar = .current) -> Calendar {
        var cal = base
        cal.firstWeekday = 1
        return cal
    }

    /// The days the span shows around `anchor`. Day → one day; week → Sunday to
    /// Saturday; month → whole weeks covering the month (5 or 6 rows of 7), so
    /// the grid always starts on a Sunday and ends on a Saturday.
    public static func days(for span: CalendarSpan, anchor: Date, calendar base: Calendar = .current) -> [Date] {
        let cal = sundayCalendar(base: base)
        let day = cal.startOfDay(for: anchor)
        switch span {
        case .day:
            return [day]
        case .week:
            let start = startOfWeek(day, calendar: cal)
            return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        case .month:
            guard let monthInterval = cal.dateInterval(of: .month, for: day) else { return [day] }
            let first = startOfWeek(monthInterval.start, calendar: cal)
            let lastDay = cal.date(byAdding: .day, value: -1, to: monthInterval.end) ?? monthInterval.start
            let lastWeekStart = startOfWeek(lastDay, calendar: cal)
            let last = cal.date(byAdding: .day, value: 6, to: lastWeekStart) ?? lastDay
            var result: [Date] = []
            var cursor = first
            while cursor <= last {
                result.append(cursor)
                guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
            }
            return result
        }
    }

    /// The window to fetch events and chores for: the first shown day's start to
    /// the day after the last shown day.
    public static func interval(for span: CalendarSpan, anchor: Date, calendar base: Calendar = .current) -> DateInterval {
        let cal = sundayCalendar(base: base)
        let shown = days(for: span, anchor: anchor, calendar: cal)
        let start = shown.first ?? cal.startOfDay(for: anchor)
        let lastDay = shown.last ?? start
        let end = cal.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
        return DateInterval(start: start, end: end)
    }

    /// Moves the anchor one span forward (+1) or back (-1).
    public static func step(_ anchor: Date, span: CalendarSpan, by direction: Int, calendar base: Calendar = .current) -> Date {
        let cal = sundayCalendar(base: base)
        switch span {
        case .day: return cal.date(byAdding: .day, value: direction, to: anchor) ?? anchor
        case .week: return cal.date(byAdding: .day, value: 7 * direction, to: anchor) ?? anchor
        case .month: return cal.date(byAdding: .month, value: direction, to: anchor) ?? anchor
        }
    }

    /// Every calendar day an event touches inside `interval`. A timed event that
    /// runs past midnight shows on both days. Ends are treated as exclusive, which
    /// is right for all-day events too (EventKit ends a one-day all-day event at
    /// the next midnight or at 23:59:59, and both land on the same single day).
    public static func daysCovered(
        start: Date, end: Date, within interval: DateInterval, calendar base: Calendar = .current
    ) -> [Date] {
        let cal = sundayCalendar(base: base)
        let first = cal.startOfDay(for: max(start, interval.start))
        // The last instant that still belongs to the event.
        let effectiveEnd = end > start ? end.addingTimeInterval(-1) : start
        let lastInstant = min(effectiveEnd, interval.end.addingTimeInterval(-1))
        let last = cal.startOfDay(for: lastInstant)
        guard first <= last else { return interval.contains(start) ? [cal.startOfDay(for: start)] : [] }
        var result: [Date] = []
        var cursor = first
        while cursor <= last {
            result.append(cursor)
            guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    private static func startOfWeek(_ date: Date, calendar cal: Calendar) -> Date {
        let weekday = cal.component(.weekday, from: date) // 1 = Sunday
        return cal.date(byAdding: .day, value: -(weekday - 1), to: cal.startOfDay(for: date)) ?? date
    }
}
