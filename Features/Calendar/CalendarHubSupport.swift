import FamilyCore
import SwiftUI

// Shared pieces for the family calendar hub: the day/item values the Day, Week
// and Month layouts draw, the person filter, and the inline adult gate switch.

/// One thing on a day: a kid's chore or a calendar event, already coloured and
/// labelled for whoever it belongs to.
struct HubItem: Identifiable, Hashable {
    enum Kind: Hashable {
        case chore(ChoreOccurrence)
        case event(CalendarEventItem)
    }

    let id: String
    let kind: Kind
    let owner: CalendarOwner
    /// The person's name when it belongs to someone ("Maryn"), nil for family.
    let ownerName: String?
    let color: Color
    /// The person's text-safe colour (a child's `textInk`), used behind the
    /// white initial so the badge clears contrast even for Arthur's light green.
    let ink: Color
    let title: String
    let symbol: String?
    let isAllDay: Bool
    let start: Date?

    /// Short time text: "3:30 PM", "All day", or "Chore".
    var timeText: String {
        switch kind {
        case .chore: return "Chore"
        case .event(let event):
            if event.isAllDay { return "All day" }
            return HubFormat.time.string(from: event.start)
        }
    }

    var accessibilityText: String {
        var parts = [title]
        if let ownerName { parts.append(ownerName) }
        switch kind {
        case .chore(let occ): parts.append("chore, \(occ.ticketValue) ticket\(occ.ticketValue == 1 ? "" : "s")")
        case .event(let event):
            parts.append(event.isAllDay
                ? "all day"
                : "\(HubFormat.time.string(from: event.start)) to \(HubFormat.time.string(from: event.end))")
            parts.append(event.calendarTitle)
        }
        return parts.joined(separator: ", ")
    }

    var initial: String? {
        guard let ownerName, let first = ownerName.trimmingCharacters(in: .whitespaces).first else { return nil }
        return String(first).uppercased()
    }
}

/// Everything one day shows.
struct HubDay: Identifiable {
    let date: Date
    let items: [HubItem]
    let meals: [MealSlot: PlannedMeal]
    var id: Date { date }

    var isToday: Bool { Calendar.current.isDateInToday(date) }

    var eventItems: [HubItem] {
        items.filter { if case .event = $0.kind { return true } else { return false } }
    }

    /// Each kid's chores for the day folded into one group, so the week and
    /// month grids show "Finley · 3 chores" instead of burying the events.
    var choreGroups: [ChoreGroup] {
        var order: [String] = []
        var byOwner: [String: [HubItem]] = [:]
        for item in items {
            guard case .chore = item.kind else { continue }
            let key = item.owner.storageKey
            if byOwner[key] == nil { order.append(key) }
            byOwner[key, default: []].append(item)
        }
        return order.compactMap { key in
            guard let rows = byOwner[key], let first = rows.first else { return nil }
            return ChoreGroup(id: key, name: first.ownerName ?? "", color: first.color, ink: first.ink, items: rows)
        }
    }
    var allDayEvents: [HubItem] { eventItems.filter { $0.start == nil } }
    var timedItems: [HubItem] { items.filter { $0.start != nil } }
    var choreItems: [HubItem] {
        items.filter { if case .chore = $0.kind { return true } else { return false } }
    }
}

/// One kid's chores on one day, shown as a single summary chip.
struct ChoreGroup: Identifiable {
    let id: String
    let name: String
    let color: Color
    let ink: Color
    let items: [HubItem]

    var initial: String { name.first.map { String($0).uppercased() } ?? "?" }
    var countText: String { "\(items.count) chore\(items.count == 1 ? "" : "s")" }
}

/// One choice in the person filter row.
struct HubPerson: Identifiable, Hashable {
    let owner: CalendarOwner?
    let name: String
    let color: Color
    let child: Child?

    var id: String { owner?.storageKey ?? "everyone" }

    static func == (lhs: HubPerson, rhs: HubPerson) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

enum HubFormat {
    static let time: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    static func formatter(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }

    static let weekdayShort = formatter("EEE")
    static let dayNumber = formatter("d")
    static let dayLong = formatter("EEEEMMMMd")
    static let monthYear = formatter("MMMMyyyy")
    static let monthDay = formatter("MMMd")
}

extension Color {
    init(rgba: CalendarRGBA) {
        self.init(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
    }
}

// MARK: Adult gate switch

private struct AdultGateRequiredKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Whether adding or changing things asks for Face ID / passcode first. True
    /// on the shared iPhone/iPad (§3.5); the Mac app turns it off, as it already
    /// does for its Parents area, because that is her own unlocked machine.
    var adultGateRequired: Bool {
        get { self[AdultGateRequiredKey.self] }
        set { self[AdultGateRequiredKey.self] = newValue }
    }
}

/// A small coloured circle with the owner's initial, so an item's person is
/// readable without relying on colour alone (§3.2).
struct OwnerBadge: View {
    let item: HubItem
    var size: CGFloat = 18

    var body: some View {
        if let initial = item.initial {
            InitialBadge(initial: initial, ink: item.ink, size: size)
        }
    }
}

/// A fixed-size coloured disc with a white initial. Decorative (the name is
/// always in the label beside it), so it keeps its size at every text size
/// instead of the letter outgrowing the circle.
struct InitialBadge: View {
    let initial: String
    let ink: Color
    var size: CGFloat = 18

    var body: some View {
        Text(initial)
            .font(.system(size: size * 0.58, weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(ink))
            .accessibilityHidden(true)
    }
}
