import Foundation
#if canImport(EventKit)
import EventKit
#endif
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// EventKit adapter (CLAUDE.md §6/§8): reads the device's calendars and events
/// so the family screen can aggregate them, with **no third-party SDK**. The
/// household's Google calendars flow in only via the Calendar account the family
/// already has on the device, so nothing about the children leaves Apple's
/// ecosystem (§5). Every EventKit type is flattened to a `Sendable` value before
/// it leaves this file — no `EKEvent`/`EKCalendar` escapes into the view layer.
public final class EventKitCalendarService {
    public enum Access: Sendable { case notDetermined, granted, denied }

    #if canImport(EventKit)
    private let store = EKEventStore()
    #endif

    public init() {}

    /// Current authorization, without prompting. `.writeOnly` counts as denied
    /// here because this screen *reads* events; the chore overlay still shows.
    public var access: Access {
        #if canImport(EventKit)
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .granted
        case .denied, .restricted, .writeOnly: return .denied
        case .notDetermined: return .notDetermined
        @unknown default: return .notDetermined
        }
        #else
        return .denied
        #endif
    }

    /// Prompts for full calendar access (iOS 17 / macOS 14 API) and returns the
    /// resulting state. Safe to call when already decided — it just resolves.
    public func requestAccess() async -> Access {
        #if canImport(EventKit)
        _ = try? await store.requestFullAccessToEvents()
        #endif
        return access
    }

    /// Every event calendar the device can see, each tagged with the child it
    /// belongs to when its name matches one (a "Finley" calendar → `.finley`).
    public func sources() -> [CalendarSource] {
        #if canImport(EventKit)
        return store.calendars(for: .event)
            .map { cal in
                CalendarSource(
                    id: cal.calendarIdentifier,
                    title: cal.title,
                    color: Self.rgba(cal.cgColor),
                    matchedChild: CalendarSource.child(forCalendarTitle: cal.title),
                    accountTitle: cal.source?.title ?? "",
                    accountKind: Self.accountKind(cal),
                    allowsWrites: cal.allowsContentModifications
                )
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        #else
        return []
        #endif
    }

    /// Events in `interval`, limited to `calendarIDs` (nil = all). Returns [] if
    /// access hasn't been granted, so callers can always call it safely.
    public func events(in interval: DateInterval, calendarIDs: Set<String>?) -> [CalendarEventItem] {
        #if canImport(EventKit)
        guard access == .granted else { return [] }
        let all = store.calendars(for: .event)
        let chosen = calendarIDs.map { ids in all.filter { ids.contains($0.calendarIdentifier) } } ?? all
        guard !chosen.isEmpty else { return [] }

        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: chosen)
        return store.events(matching: predicate).map { event in
            let calendarTitle = event.calendar.title
            return CalendarEventItem(
                id: event.eventIdentifier ?? UUID().uuidString,
                title: event.title ?? "(untitled)",
                start: event.startDate,
                end: event.endDate,
                isAllDay: event.isAllDay,
                calendarID: event.calendar.calendarIdentifier,
                calendarTitle: calendarTitle,
                color: Self.rgba(event.calendar.cgColor),
                childID: CalendarSource.child(forCalendarTitle: calendarTitle),
                location: event.location.flatMap { $0.isEmpty ? nil : $0 }
            )
        }
        #else
        return []
        #endif
    }

    public enum WriteError: LocalizedError {
        case noAccess, calendarMissing, readOnly, emptyTitle, failed(String)

        public var errorDescription: String? {
            switch self {
            case .noAccess: return "Calendar access is off."
            case .calendarMissing: return "That calendar isn't on this device any more."
            case .readOnly: return "That calendar can't be changed from here."
            case .emptyTitle: return "Give the event a name."
            case .failed(let message): return message
            }
        }
    }

    /// The calendar the device uses for new events, if it can take writes.
    public var defaultWritableCalendarID: String? {
        #if canImport(EventKit)
        guard let cal = store.defaultCalendarForNewEvents, cal.allowsContentModifications else { return nil }
        return cal.calendarIdentifier
        #else
        return nil
        #endif
    }

    /// Saves a new event into the calendar the adult picked (Google, iCloud…);
    /// EventKit hands it to that account, so it reaches Google Calendar too.
    /// Returns the new event's identifier, for undo.
    @discardableResult
    public func createEvent(_ draft: EventDraft) throws -> String {
        #if canImport(EventKit)
        guard access == .granted else { throw WriteError.noAccess }
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw WriteError.emptyTitle }
        guard let cal = store.calendar(withIdentifier: draft.calendarID) else { throw WriteError.calendarMissing }
        guard cal.allowsContentModifications else { throw WriteError.readOnly }
        let event = EKEvent(eventStore: store)
        event.calendar = cal
        event.title = title
        event.isAllDay = draft.isAllDay
        event.startDate = draft.start
        event.endDate = max(draft.end, draft.start)
        let location = draft.location.trimmingCharacters(in: .whitespacesAndNewlines)
        if !location.isEmpty { event.location = location }
        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            throw WriteError.failed(error.localizedDescription)
        }
        return event.eventIdentifier ?? ""
        #else
        throw WriteError.noAccess
        #endif
    }

    /// Removes one event this screen created (used by Undo right after adding).
    public func removeEvent(id: String) {
        #if canImport(EventKit)
        guard access == .granted, !id.isEmpty, let event = store.event(withIdentifier: id) else { return }
        try? store.remove(event, span: .thisEvent, commit: true)
        #endif
    }

    /// Posted when anything in the device's calendar database changes (a Google
    /// sync landing, an edit in the Calendar app). Screens reload on it.
    public static var storeChanged: Notification.Name {
        #if canImport(EventKit)
        return .EKEventStoreChanged
        #else
        return Notification.Name("FamilyAppilyEventStoreChanged")
        #endif
    }

    private static let markerPrefix = "[FAMILYAPPILY:"

    /// Reconciles weekly recurring all-day chore events in each child's own
    /// calendar (matched by name) to `desired`: creates missing ones, removes
    /// stale ones, and refreshes changed titles — touching **only** events this
    /// app tagged (never the family's real events). Requires full (write)
    /// access; a no-op that returns zeros otherwise. Pass `desired: []` to
    /// remove everything write-through added (i.e. when the adult turns it off).
    public func syncFixedChoreEvents(desired: [FixedChoreEvent], now: Date = .now) -> ChoreSyncSummary {
        #if canImport(EventKit)
        guard access == .granted else { return ChoreSyncSummary(created: 0, removed: 0, skippedChildren: []) }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 35, to: start) ?? start

        // Writable calendars matched to a child by name (skip read-only ones
        // like holidays/subscriptions, and any calendar not named for a child).
        var calByChild: [ChildID: EKCalendar] = [:]
        for cal in store.calendars(for: .event) where cal.allowsContentModifications {
            if let child = CalendarSource.child(forCalendarTitle: cal.title) { calByChild[child] = cal }
        }

        let desiredByChild = Dictionary(grouping: desired, by: \.childID)
        var created = 0
        var removed = 0
        let skipped = Set(desired.map(\.childID)).filter { calByChild[$0] == nil }

        for (child, cal) in calByChild {
            let wantByMarker = Dictionary(
                (desiredByChild[child] ?? []).map { ($0.marker, $0) },
                uniquingKeysWith: { first, _ in first }
            )

            // Our previously-written events in this calendar, within the window.
            let predicate = store.predicateForEvents(withStart: start, end: end, calendars: [cal])
            var existingByMarker: [String: EKEvent] = [:]
            for event in store.events(matching: predicate) {
                guard let marker = Self.marker(in: event.notes), existingByMarker[marker] == nil else { continue }
                existingByMarker[marker] = event
            }

            // Create the ones we want but don't have yet.
            for (marker, want) in wantByMarker where existingByMarker[marker] == nil {
                let event = EKEvent(eventStore: store)
                event.calendar = cal
                event.title = want.label
                event.isAllDay = true
                let day = Self.nextDate(weekday: want.weekday, from: start, calendar: calendar)
                event.startDate = day
                event.endDate = day
                event.notes = "Family Appily chore\n\(Self.markerPrefix)\(marker)]"
                event.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil))
                if (try? store.save(event, span: .thisEvent, commit: false)) != nil { created += 1 }
            }

            // Remove ours that are no longer wanted; refresh changed titles.
            for (marker, event) in existingByMarker {
                if let want = wantByMarker[marker] {
                    if event.title != want.label {
                        event.title = want.label
                        try? store.save(event, span: .futureEvents, commit: false)
                    }
                } else if (try? store.remove(event, span: .futureEvents, commit: false)) != nil {
                    removed += 1
                }
            }
        }

        try? store.commit()
        return ChoreSyncSummary(created: created, removed: removed, skippedChildren: Array(skipped))
        #else
        return ChoreSyncSummary(created: 0, removed: 0, skippedChildren: [])
        #endif
    }

    #if canImport(EventKit)
    private static func accountKind(_ cal: EKCalendar) -> CalendarAccountKind {
        if cal.type == .birthday { return .birthdays }
        if cal.type == .subscription { return .subscribed }
        guard let source = cal.source else { return .other }
        let type: String
        switch source.sourceType {
        case .calDAV: type = "calDAV"
        case .exchange: type = "exchange"
        case .local: type = "local"
        case .subscribed: type = "subscribed"
        case .birthdays: type = "birthdays"
        default: type = "other"
        }
        return CalendarAccountKind.classify(sourceType: type, sourceTitle: source.title)
    }

    private static func rgba(_ cgColor: CGColor?) -> CalendarRGBA? {
        guard let cgColor, let components = cgColor.components else { return nil }
        switch components.count {
        case 2: // grayscale + alpha
            let white = Double(components[0])
            return CalendarRGBA(red: white, green: white, blue: white, alpha: Double(components[1]))
        case 4...: // RGBA
            return CalendarRGBA(red: Double(components[0]), green: Double(components[1]), blue: Double(components[2]), alpha: Double(components[3]))
        default:
            return nil
        }
    }

    private static func marker(in notes: String?) -> String? {
        guard let notes, let open = notes.range(of: markerPrefix) else { return nil }
        let rest = notes[open.upperBound...]
        guard let close = rest.firstIndex(of: "]") else { return nil }
        return String(rest[..<close])
    }

    private static func nextDate(weekday: Int, from: Date, calendar: Calendar) -> Date {
        let targetFoundationWeekday = weekday + 1  // 0…6 → 1…7 (Sun…Sat)
        let start = calendar.startOfDay(for: from)
        for offset in 0..<7 {
            if let day = calendar.date(byAdding: .day, value: offset, to: start),
               calendar.component(.weekday, from: day) == targetFoundationWeekday {
                return day
            }
        }
        return start
    }
    #endif
}
