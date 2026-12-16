import Foundation
#if canImport(EventKit)
import EventKit
#endif
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// EventKit adapter for the shopping list (§6: Reminders carries the shared
/// task list). The family picks one Reminders list ("Groceries"); everything on
/// it shows here, and anything added here lands in that list, so Siri ("add eggs
/// to Groceries"), the Watch, and an adult on another Apple ID who shares the
/// list all see the same items. Every EventKit type is flattened before it
/// leaves this file.
public final class RemindersShoppingService {
    public enum Access: Sendable { case notDetermined, granted, denied }

    #if canImport(EventKit)
    private let store = EKEventStore()
    #endif

    public init() {}

    public var access: Access {
        #if canImport(EventKit)
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: return .granted
        case .denied, .restricted, .writeOnly: return .denied
        case .notDetermined: return .notDetermined
        @unknown default: return .notDetermined
        }
        #else
        return .denied
        #endif
    }

    public func requestAccess() async -> Access {
        #if canImport(EventKit)
        _ = try? await store.requestFullAccessToReminders()
        #endif
        return access
    }

    /// Every Reminders list on the device that can take new items.
    public func lists() -> [ShoppingListSource] {
        #if canImport(EventKit)
        guard access == .granted else { return [] }
        return store.calendars(for: .reminder)
            .filter(\.allowsContentModifications)
            .map { cal in
                ShoppingListSource(
                    id: cal.calendarIdentifier,
                    title: cal.title,
                    accountTitle: cal.source?.title ?? "",
                    color: Self.rgba(cal.cgColor)
                )
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        #else
        return []
        #endif
    }

    /// Finds the chosen list again: by identifier first, then by title (an
    /// identifier can change after a full re-sync of the account).
    public func resolveList(id: String, title: String) -> ShoppingListSource? {
        let all = lists()
        if let byID = all.first(where: { $0.id == id }) { return byID }
        guard !title.isEmpty else { return nil }
        return all.first { $0.title.caseInsensitiveCompare(title) == .orderedSame }
    }

    /// Makes a new Reminders list, only when an adult asks for one by tapping
    /// "Make a list" (§6: never silently). It goes into the default Reminders
    /// account, so it syncs like any other list.
    public func createList(named name: String) throws -> ShoppingListSource {
        #if canImport(EventKit)
        guard access == .granted else { throw ShoppingError.noAccess }
        let list = EKCalendar(for: .reminder, eventStore: store)
        list.title = name
        guard let source = store.defaultCalendarForNewReminders()?.source
            ?? store.sources.first(where: { $0.sourceType == .calDAV })
            ?? store.sources.first(where: { $0.sourceType == .local })
        else { throw ShoppingError.failed("No Reminders account on this device.") }
        list.source = source
        do {
            try store.saveCalendar(list, commit: true)
        } catch {
            throw ShoppingError.failed(error.localizedDescription)
        }
        return ShoppingListSource(id: list.calendarIdentifier, title: list.title, accountTitle: source.title, color: Self.rgba(list.cgColor))
        #else
        throw ShoppingError.noAccess
        #endif
    }

    /// The list's open items, plus anything checked off in the last two days so a
    /// mis-tap at the store can be undone by tapping again.
    public func items(listID: String, now: Date = .now) async -> [ShoppingItem] {
        #if canImport(EventKit)
        guard access == .granted, let list = store.calendar(withIdentifier: listID) else { return [] }
        let open = await fetch(store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: [list]))
        let since = Calendar.current.date(byAdding: .day, value: -2, to: now) ?? now
        let done = await fetch(store.predicateForCompletedReminders(withCompletionDateStarting: since, ending: nil, calendars: [list]))
        return open + done
        #else
        return []
        #endif
    }

    @discardableResult
    public func add(title: String, quantity: String, listID: String) throws -> String {
        #if canImport(EventKit)
        guard access == .granted else { throw ShoppingError.noAccess }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw ShoppingError.emptyTitle }
        guard let list = store.calendar(withIdentifier: listID) else { throw ShoppingError.listMissing }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = name
        let amount = quantity.trimmingCharacters(in: .whitespacesAndNewlines)
        if !amount.isEmpty { reminder.notes = amount }
        do {
            try store.save(reminder, commit: true)
        } catch {
            throw ShoppingError.failed(error.localizedDescription)
        }
        return reminder.calendarItemIdentifier
        #else
        throw ShoppingError.noAccess
        #endif
    }

    /// Adds several items in one save (a meal's ingredients). Returns how many.
    public func addAll(_ lines: [(title: String, quantity: String)], listID: String) throws -> Int {
        #if canImport(EventKit)
        guard access == .granted else { throw ShoppingError.noAccess }
        guard let list = store.calendar(withIdentifier: listID) else { throw ShoppingError.listMissing }
        var count = 0
        for line in lines {
            let name = line.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let reminder = EKReminder(eventStore: store)
            reminder.calendar = list
            reminder.title = name
            if !line.quantity.isEmpty { reminder.notes = line.quantity }
            if (try? store.save(reminder, commit: false)) != nil { count += 1 }
        }
        do {
            try store.commit()
        } catch {
            throw ShoppingError.failed(error.localizedDescription)
        }
        return count
        #else
        throw ShoppingError.noAccess
        #endif
    }

    /// Checks an item off, or back on. Reversible by design, so anyone can do it.
    public func setDone(_ done: Bool, itemID: String) {
        #if canImport(EventKit)
        guard access == .granted, let reminder = store.calendarItem(withIdentifier: itemID) as? EKReminder else { return }
        reminder.isCompleted = done
        try? store.save(reminder, commit: true)
        #endif
    }

    public enum ShoppingError: LocalizedError {
        case noAccess, listMissing, emptyTitle, failed(String)

        public var errorDescription: String? {
            switch self {
            case .noAccess: return "Reminders access is off."
            case .listMissing: return "That list isn't on this device any more."
            case .emptyTitle: return "Type an item first."
            case .failed(let message): return message
            }
        }
    }

    #if canImport(EventKit)
    private func fetch(_ predicate: NSPredicate) async -> [ShoppingItem] {
        await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let items = (reminders ?? []).map { reminder in
                    ShoppingItem(
                        id: reminder.calendarItemIdentifier,
                        title: reminder.title ?? "",
                        quantity: (reminder.notes ?? "")
                            .split(whereSeparator: \.isNewline).first.map(String.init)?
                            .trimmingCharacters(in: .whitespaces) ?? "",
                        isDone: reminder.isCompleted
                    )
                }
                continuation.resume(returning: items.filter { !$0.title.isEmpty })
            }
        }
    }

    private static func rgba(_ cgColor: CGColor?) -> CalendarRGBA? {
        guard let cgColor, let c = cgColor.components else { return nil }
        if c.count >= 4 { return CalendarRGBA(red: Double(c[0]), green: Double(c[1]), blue: Double(c[2]), alpha: Double(c[3])) }
        if c.count == 2 { return CalendarRGBA(red: Double(c[0]), green: Double(c[0]), blue: Double(c[0]), alpha: Double(c[1])) }
        return nil
    }
    #endif
}
