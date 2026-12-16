import Foundation

/// One line on the family shopping list. The list itself lives in Apple
/// Reminders (§6: Reminders carries the shared task list, so Siri, the Watch and
/// a list shared with another adult all work for free). This is a flattened,
/// Sendable copy of one reminder; the amount is kept in the reminder's notes.
public struct ShoppingItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let quantity: String
    public let isDone: Bool

    public init(id: String, title: String, quantity: String, isDone: Bool) {
        self.id = id
        self.title = title
        self.quantity = quantity
        self.isDone = isDone
    }

    public var section: GrocerySection { GrocerySection.classify(title) }
}

/// A Reminders list the shopping list can live in.
public struct ShoppingListSource: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let accountTitle: String
    public let color: CalendarRGBA?

    public init(id: String, title: String, accountTitle: String, color: CalendarRGBA?) {
        self.id = id
        self.title = title
        self.accountTitle = accountTitle
        self.color = color
    }
}

/// Store sections the list is grouped by, in walking order. Worked out on the
/// device from the item's name; nothing is stored, so renaming an item in
/// Reminders re-sorts it.
public enum GrocerySection: String, CaseIterable, Identifiable, Sendable {
    case produce, bakery, dairy, meat, pantry, frozen, drinks, snacks, household, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .produce: return "Produce"
        case .bakery: return "Bakery"
        case .dairy: return "Dairy & Eggs"
        case .meat: return "Meat & Fish"
        case .pantry: return "Pantry"
        case .frozen: return "Frozen"
        case .drinks: return "Drinks"
        case .snacks: return "Snacks"
        case .household: return "Household"
        case .other: return "Everything else"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .produce: return "carrot.fill"
        case .bakery: return "birthday.cake.fill"
        case .dairy: return "cup.and.saucer.fill"
        case .meat: return "fish.fill"
        case .pantry: return "takeoutbag.and.cup.and.straw.fill"
        case .frozen: return "snowflake"
        case .drinks: return "waterbottle.fill"
        case .snacks: return "popcorn.fill"
        case .household: return "house.fill"
        case .other: return "basket.fill"
        }
    }

    /// Checked in this order, so "frozen peas" lands in Frozen before Produce
    /// and "peanut butter" in Pantry before Dairy. Words match at the start of a
    /// word, so "tea" does not catch "steak" and "oil" does not catch "foil".
    private static let rules: [(GrocerySection, [String])] = [
        // Exact phrases that the broad words below would misfile.
        (.produce, ["watermelon", "bell pepper", "sweet potato", "jalapeno", "jalapeño", "green onion",
                    "spring onion", "corn on the cob", "eggplant", "butternut"]),
        (.bakery, ["hamburger bun", "hot dog bun", "bread crumb"]),
        (.pantry, ["black pepper", "peanut butter", "almond butter", "pepper flake", "coconut milk",
                   "cornstarch", "corn starch", "tomato sauce", "tomato paste", "canned tomato"]),
        (.frozen, ["frozen", "ice cream", "popsicle", "freezer"]),
        (.household, ["paper towel", "toilet paper", "tissue", "detergent", "soap", "dish", "trash bag",
                      "foil", "plastic wrap", "sponge", "shampoo", "toothpaste", "diaper", "wipes",
                      "batteries", "bleach", "cleaner", "lotion", "deodorant", "napkin"]),
        (.pantry, ["pasta", "spaghetti", "noodle", "rice", "flour", "sugar",
                   "oil", "vinegar", "sauce", "salsa", "canned", "beans", "soup", "broth", "stock",
                   "cereal", "oats", "oatmeal", "honey", "jam", "jelly", "syrup", "spice", "salt",
                   "cinnamon", "vanilla", "baking", "ketchup", "mustard", "mayo", "dressing", "lentil",
                   "quinoa", "tortilla", "taco shell", "coffee", "tea", "nutella", "seasoning"]),
        (.dairy, ["milk", "cheese", "cheddar", "mozzarella", "parmesan", "yogurt", "yoghurt", "butter",
                  "cream", "egg", "sour cream", "cottage"]),
        (.meat, ["chicken", "beef", "pork", "turkey", "ham", "bacon", "sausage", "steak", "ground",
                 "salmon", "tuna", "shrimp", "fish", "lamb", "hot dog", "meatball", "deli"]),
        (.bakery, ["bread", "bagel", "bun", "roll", "muffin", "croissant", "pita", "naan", "cake",
                   "baguette", "english muffin"]),
        (.drinks, ["juice", "soda", "water", "sparkling", "lemonade", "kombucha", "seltzer", "gatorade"]),
        (.snacks, ["chip", "cracker", "cookie", "pretzel", "popcorn", "granola", "candy", "chocolate",
                   "goldfish", "fruit snack", "nuts", "trail mix"]),
        (.produce, ["apple", "banana", "orange", "lemon", "lime", "grape", "berry", "berries", "strawberr",
                    "blueberr", "raspberr", "melon", "peach", "pear", "plum", "mango", "pineapple", "avocado",
                    "tomato", "potato", "onion", "garlic", "carrot", "celery", "lettuce", "spinach", "kale",
                    "cucumber", "zucchini", "squash", "broccoli", "cauliflower", "pepper", "corn", "mushroom",
                    "cabbage", "herb", "cilantro", "parsley", "basil", "ginger", "salad", "green bean",
                    "sweet potato", "asparagus", "kiwi", "cherr", "fruit", "veg"]),
    ]

    public static func classify(_ title: String) -> GrocerySection {
        let name = " " + title.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: ",", with: " ") + " "
        for (section, words) in rules where words.contains(where: { name.contains(" " + $0) }) {
            return section
        }
        return .other
    }
}

/// Turns a meal's ingredient lines into shopping list lines.
public enum IngredientParser {
    private static let units: Set<String> = [
        "lb", "lbs", "pound", "pounds", "oz", "ounce", "ounces", "g", "kg", "ml", "l", "liter", "litre",
        "cup", "cups", "tbsp", "tsp", "tablespoon", "tablespoons", "teaspoon", "teaspoons", "ct", "can",
        "cans", "jar", "jars", "bag", "bags", "box", "boxes", "pkg", "pack", "packs", "package", "dozen",
        "bunch", "bunches", "clove", "cloves", "head", "heads", "loaf", "loaves", "bottle", "bottles",
        "gallon", "gallons", "quart", "pint", "stick", "sticks", "slice", "slices",
    ]

    /// "2 lb potatoes" → ("potatoes", "2 lb"); "1/2 cup sugar" → ("sugar", "1/2 cup");
    /// "Eggs" → ("Eggs", ""). Blank lines and bullets are ignored by `lines`.
    public static func parse(_ line: String) -> (title: String, quantity: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        var words = trimmed.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var quantity: [String] = []
        while let first = words.first, isAmount(first), words.count > 1 {
            quantity.append(first)
            words.removeFirst()
        }
        if !quantity.isEmpty, let first = words.first, words.count > 1,
           units.contains(first.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,"))) {
            quantity.append(first)
            words.removeFirst()
        }
        if let first = words.first, first.lowercased() == "of", words.count > 1, !quantity.isEmpty {
            words.removeFirst()
        }
        let title = words.joined(separator: " ")
        return (title.isEmpty ? trimmed : title, quantity.joined(separator: " "))
    }

    /// Splits a meal's ingredients text into clean lines (drops blanks, "- " and "• ").
    public static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { line in
                var s = line.trimmingCharacters(in: .whitespaces)
                while let first = s.first, "-•*".contains(first) { s.removeFirst() }
                return s.trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
    }

    /// The ingredients not already waiting on the list (compared by name, ignoring
    /// case and a trailing "s"). Items already checked off count as missing, so
    /// they go back on: they were bought for an earlier meal.
    public static func missing(_ ingredients: [String], from items: [ShoppingItem]) -> [(title: String, quantity: String)] {
        var have = Set(items.filter { !$0.isDone }.map { key($0.title) })
        var result: [(String, String)] = []
        for line in ingredients {
            let parsed = parse(line)
            let k = key(parsed.title)
            guard !k.isEmpty, !have.contains(k) else { continue }
            have.insert(k)
            result.append(parsed)
        }
        return result
    }

    static func key(_ title: String) -> String {
        var k = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if k.hasSuffix("es"), k.count > 4, k.hasSuffix("oes") { k.removeLast(2) }
        else if k.hasSuffix("s"), k.count > 3, !k.hasSuffix("ss") { k.removeLast() }
        return k
    }

    private static func isAmount(_ word: String) -> Bool {
        let fractions = CharacterSet(charactersIn: "½¼¾⅓⅔⅛")
        let allowed = CharacterSet.decimalDigits.union(CharacterSet(charactersIn: "/.-x")).union(fractions)
        guard let first = word.unicodeScalars.first,
              CharacterSet.decimalDigits.union(fractions).contains(first) else { return false }
        return word.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}
