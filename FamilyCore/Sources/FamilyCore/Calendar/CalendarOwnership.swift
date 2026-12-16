import Foundation

/// Who a calendar belongs to, so its events can wear that person's colour the
/// way a family wall calendar does. A child's calendar is matched by name
/// automatically ("Maryn" → Maryn); everything else is the whole family's until
/// an adult says otherwise. Kept per device: EventKit calendar identifiers are
/// device-local, so syncing these would not line up on another device anyway.
public enum CalendarOwner: Hashable, Sendable {
    /// Everyone's: shown under every person filter, in the calendar's own colour.
    case family
    /// The grown-ups' own calendars (work, appointments): calendar's own colour.
    case grownUps
    /// One child, by `Child.id` (legend kids and parent-added kids alike).
    case child(String)

    public var storageKey: String {
        switch self {
        case .family: return "family"
        case .grownUps: return "grown-ups"
        case .child(let id): return "child:\(id)"
        }
    }

    public init?(storageKey: String) {
        switch storageKey {
        case "family": self = .family
        case "grown-ups": self = .grownUps
        default:
            guard storageKey.hasPrefix("child:") else { return nil }
            let id = String(storageKey.dropFirst("child:".count))
            guard !id.isEmpty else { return nil }
            self = .child(id)
        }
    }
}

public enum CalendarOwnership {
    /// The owner of one calendar: an adult's explicit choice first, then a
    /// child whose name is the calendar's title, else the whole family.
    /// `children` is (id, name) for every child on the roster.
    public static func owner(
        calendarID: String,
        calendarTitle: String,
        overrides: [String: CalendarOwner],
        children: [(id: String, name: String)]
    ) -> CalendarOwner {
        if let chosen = overrides[calendarID] {
            if case .child(let id) = chosen, !children.contains(where: { $0.id == id }) {
                // The child was removed from the roster; fall through to the default.
            } else {
                return chosen
            }
        }
        let title = calendarTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = children.first(where: {
            !$0.name.isEmpty && $0.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(title) == .orderedSame
        }) {
            return .child(match.id)
        }
        return .family
    }

    /// Whether an item owned by `owner` shows under `filter` (nil = Everyone).
    /// Family items show for every person; a child's or the grown-ups' items
    /// show only under their own filter (and Everyone).
    public static func isVisible(owner: CalendarOwner, filter: CalendarOwner?) -> Bool {
        guard let filter else { return true }
        if owner == .family { return true }
        return owner == filter
    }

    /// Encodes the adult's choices for `@AppStorage` as "calendarID=key" lines.
    public static func encode(_ overrides: [String: CalendarOwner]) -> String {
        overrides
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.storageKey)" }
            .joined(separator: "\n")
    }

    public static func decode(_ text: String) -> [String: CalendarOwner] {
        var result: [String: CalendarOwner] = [:]
        for line in text.split(separator: "\n") {
            guard let eq = line.lastIndex(of: "=") else { continue }
            let id = String(line[..<eq])
            guard !id.isEmpty, let owner = CalendarOwner(storageKey: String(line[line.index(after: eq)...])) else { continue }
            result[id] = owner
        }
        return result
    }
}
