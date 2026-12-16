import Foundation
import SwiftData

/// The four meal slots each day has, in the order they're shown.
public enum MealSlot: String, CaseIterable, Identifiable, Codable, Sendable {
    case breakfast, lunch, dinner, snack

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .breakfast: return "Breakfast"
        case .lunch: return "Lunch"
        case .dinner: return "Dinner"
        case .snack: return "Snack"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .breakfast: return "sunrise.fill"
        case .lunch: return "sun.max.fill"
        case .dinner: return "fork.knife"
        case .snack: return "carrot.fill"
        }
    }
}

/// One planned meal on one day, in the family's own SwiftData store (synced by
/// their private iCloud, D4) — her choice on 2026-12-16 over writing meals into
/// a Google calendar. Ingredients are plain lines so they can go onto the
/// Reminders shopping list.
///
/// The day is stored as "yyyy-MM-dd" text, not a `Date`, so Tuesday's dinner
/// stays on Tuesday when a device changes time zone (§6's timezone case).
/// No `.unique` and every attribute defaulted, per the CloudKit rules the rest
/// of the schema follows.
@Model
public final class PlannedMeal {
    public var id: String = UUID().uuidString
    public var dayKey: String = ""
    public var slotRaw: String = MealSlot.dinner.rawValue
    public var title: String = ""
    public var ingredientsText: String = ""
    public var note: String = ""
    public var updatedAt: Date = Date()

    public init(
        id: String = UUID().uuidString,
        dayKey: String,
        slot: MealSlot,
        title: String,
        ingredientsText: String = "",
        note: String = ""
    ) {
        self.id = id
        self.dayKey = dayKey
        self.slotRaw = slot.rawValue
        self.title = title
        self.ingredientsText = ingredientsText
        self.note = note
        self.updatedAt = Date()
    }

    public var slot: MealSlot {
        get { MealSlot(rawValue: slotRaw) ?? .dinner }
        set { slotRaw = newValue.rawValue }
    }

    public var ingredients: [String] { IngredientParser.lines(ingredientsText) }
}

/// Converts between a calendar day and the "yyyy-MM-dd" key meals are filed under.
public enum MealDay {
    public static func key(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func date(for key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Past meals worth offering again: the most recent version of each distinct
    /// title, newest first. Lets a family re-plan "Taco night" with its
    /// ingredients in one tap instead of keeping a separate recipe box.
    public static func recentMeals(_ meals: [PlannedMeal], slot: MealSlot? = nil, limit: Int = 8) -> [PlannedMeal] {
        var seen = Set<String>()
        var result: [PlannedMeal] = []
        for meal in meals.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            if let slot, meal.slot != slot { continue }
            let k = meal.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !k.isEmpty, seen.insert(k).inserted else { continue }
            result.append(meal)
            if result.count == limit { break }
        }
        return result
    }
}
