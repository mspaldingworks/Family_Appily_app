import Foundation

/// An RGBA colour captured from a source calendar, kept as plain `Double`s so
/// these value types stay `Sendable` and free of any UI framework (CLAUDE.md §8:
/// nothing below the view layer imports SwiftUI/UIKit/AppKit).
public struct CalendarRGBA: Hashable, Codable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double
    public init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

/// Which kind of account a calendar arrives through. Google calendars reach the
/// app only via the Google account added to the device (Settings ▸ Calendar ▸
/// Accounts), so this is read from EventKit, never from a Google API (§5).
public enum CalendarAccountKind: String, Hashable, Codable, Sendable {
    case google, iCloud, exchange, onDevice, subscribed, birthdays, other

    public var displayName: String {
        switch self {
        case .google: return "Google"
        case .iCloud: return "iCloud"
        case .exchange: return "Exchange"
        case .onDevice: return "On this device"
        case .subscribed: return "Subscribed"
        case .birthdays: return "Birthdays"
        case .other: return "Other"
        }
    }

    /// Best guess from EventKit's source type + title. Google accounts show up as
    /// CalDAV sources whose title is the account name ("Gmail", an address).
    public static func classify(sourceType: String, sourceTitle: String) -> CalendarAccountKind {
        let title = sourceTitle.lowercased()
        switch sourceType {
        case "calDAV":
            if title.contains("gmail") || title.contains("google") { return .google }
            if title.contains("icloud") { return .iCloud }
            return .other
        case "exchange": return .exchange
        case "local": return .onDevice
        case "subscribed": return .subscribed
        case "birthdays": return .birthdays
        default: return .other
        }
    }
}

/// One calendar the device can see (an EventKit calendar), flattened to a
/// Sendable value. `matchedChild` is set when the calendar's name is one of the
/// children — e.g. the family's "Finley" Google calendar resolves to `.finley`.
/// That name match is how an external calendar is tied to an app identity,
/// with no Google API and no per-family configuration.
public struct CalendarSource: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let color: CalendarRGBA?
    public let matchedChild: ChildID?
    /// The account's own name as the device shows it ("Gmail", an address, "iCloud").
    public let accountTitle: String
    public let accountKind: CalendarAccountKind
    /// False for read-only calendars (holidays, subscriptions, a calendar shared
    /// view-only). Writes only ever go to calendars where this is true (§6).
    public let allowsWrites: Bool

    public init(
        id: String,
        title: String,
        color: CalendarRGBA?,
        matchedChild: ChildID?,
        accountTitle: String = "",
        accountKind: CalendarAccountKind = .other,
        allowsWrites: Bool = false
    ) {
        self.id = id
        self.title = title
        self.color = color
        self.matchedChild = matchedChild
        self.accountTitle = accountTitle
        self.accountKind = accountKind
        self.allowsWrites = allowsWrites
    }

    /// "Google · name@gmail.com", or just the kind when the title adds nothing.
    public var accountLabel: String {
        let trimmed = accountTitle.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.caseInsensitiveCompare(accountKind.displayName) == .orderedSame {
            return accountKind.displayName
        }
        return "\(accountKind.displayName) · \(trimmed)"
    }

    /// Maps a calendar title to a child identity by name (case-insensitive) —
    /// "Arthur" → `.arthur`. Nil for family/parent calendars (Family, Birthdays,
    /// a grown-up's own calendar). This is the whole of the auto-mapping.
    public static func child(forCalendarTitle title: String) -> ChildID? {
        ChildID(rawValue: title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}

/// One event from a source calendar, within the visible window. `childID` is
/// carried through when the event's calendar is a child's own, so the family
/// screen can render it in that child's identity colour.
public struct CalendarEventItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let calendarID: String
    public let calendarTitle: String
    public let color: CalendarRGBA?
    public let childID: ChildID?
    public let location: String?

    public init(
        id: String,
        title: String,
        start: Date,
        end: Date,
        isAllDay: Bool,
        calendarID: String,
        calendarTitle: String,
        color: CalendarRGBA?,
        childID: ChildID?,
        location: String? = nil
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.calendarID = calendarID
        self.calendarTitle = calendarTitle
        self.color = color
        self.childID = childID
        self.location = location
    }
}

/// A new event an adult is adding, routed to the calendar they picked (§6:
/// writes go back to the chosen source calendar, never a hidden app calendar).
public struct EventDraft: Hashable, Sendable {
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var calendarID: String
    public var location: String

    public init(title: String, start: Date, end: Date, isAllDay: Bool, calendarID: String, location: String = "") {
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.calendarID = calendarID
        self.location = location
    }
}
