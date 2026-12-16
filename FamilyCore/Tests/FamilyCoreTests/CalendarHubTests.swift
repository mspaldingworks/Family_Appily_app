import XCTest
@testable import FamilyCore

final class CalendarRangeTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        c.firstWeekday = 2 // a Monday-first region; the app must still start on Sunday
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testWeekStartsOnSundayEvenInMondayFirstRegion() {
        let days = CalendarRange.days(for: .week, anchor: date(2026, 12, 16), calendar: cal)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(MealDay.key(for: days[0], calendar: cal), "2026-12-13")
        XCTAssertEqual(MealDay.key(for: days[6], calendar: cal), "2026-12-19")
    }

    func testMonthGridIsWholeWeeks() {
        let days = CalendarRange.days(for: .month, anchor: date(2026, 12, 16), calendar: cal)
        XCTAssertEqual(days.count % 7, 0)
        XCTAssertEqual(MealDay.key(for: days.first!, calendar: cal), "2026-11-29")
        XCTAssertEqual(MealDay.key(for: days.last!, calendar: cal), "2027-01-02")
    }

    func testIntervalEndsAfterLastDay() {
        let interval = CalendarRange.interval(for: .day, anchor: date(2026, 12, 16), calendar: cal)
        XCTAssertEqual(interval.duration, 24 * 3600)
    }

    func testStepMovesBySpan() {
        let anchor = date(2026, 1, 31)
        XCTAssertEqual(MealDay.key(for: CalendarRange.step(anchor, span: .month, by: 1, calendar: cal), calendar: cal), "2026-02-28")
        XCTAssertEqual(MealDay.key(for: CalendarRange.step(anchor, span: .week, by: -1, calendar: cal), calendar: cal), "2026-01-24")
    }

    func testEventPastMidnightCoversBothDays() {
        let week = CalendarRange.interval(for: .week, anchor: date(2026, 12, 16), calendar: cal)
        let days = CalendarRange.daysCovered(start: date(2026, 12, 16, 22), end: date(2026, 12, 17, 1), within: week, calendar: cal)
        XCTAssertEqual(days.map { MealDay.key(for: $0, calendar: cal) }, ["2026-12-16", "2026-12-17"])
    }

    func testOneDayAllDayEventCoversOneDay() {
        let week = CalendarRange.interval(for: .week, anchor: date(2026, 12, 16), calendar: cal)
        let start = cal.startOfDay(for: date(2026, 12, 16))
        let end = cal.date(byAdding: .day, value: 1, to: start)!
        let days = CalendarRange.daysCovered(start: start, end: end, within: week, calendar: cal)
        XCTAssertEqual(days.count, 1)
    }

    func testZeroLengthEventStillShows() {
        let week = CalendarRange.interval(for: .week, anchor: date(2026, 12, 16), calendar: cal)
        let at = date(2026, 12, 15, 9)
        XCTAssertEqual(CalendarRange.daysCovered(start: at, end: at, within: week, calendar: cal).count, 1)
    }
}

final class CalendarOwnershipTests: XCTestCase {
    private let kids = [(id: "finley", name: "Finley"), (id: "kid-ab12", name: "June")]

    func testNameMatchFindsAnyChildIncludingParentAdded() {
        XCTAssertEqual(CalendarOwnership.owner(calendarID: "x", calendarTitle: " june ", overrides: [:], children: kids), .child("kid-ab12"))
        XCTAssertEqual(CalendarOwnership.owner(calendarID: "x", calendarTitle: "Finley", overrides: [:], children: kids), .child("finley"))
        XCTAssertEqual(CalendarOwnership.owner(calendarID: "x", calendarTitle: "Work", overrides: [:], children: kids), .family)
    }

    func testOverrideWinsButNotForARemovedChild() {
        XCTAssertEqual(CalendarOwnership.owner(calendarID: "x", calendarTitle: "Finley", overrides: ["x": .grownUps], children: kids), .grownUps)
        XCTAssertEqual(CalendarOwnership.owner(calendarID: "x", calendarTitle: "Work", overrides: ["x": .child("gone")], children: kids), .family)
    }

    func testFamilyItemsShowUnderEveryFilter() {
        XCTAssertTrue(CalendarOwnership.isVisible(owner: .family, filter: .child("finley")))
        XCTAssertTrue(CalendarOwnership.isVisible(owner: .child("finley"), filter: nil))
        XCTAssertFalse(CalendarOwnership.isVisible(owner: .grownUps, filter: .child("finley")))
        XCTAssertFalse(CalendarOwnership.isVisible(owner: .child("kid-ab12"), filter: .child("finley")))
    }

    func testEncodingRoundTrips() {
        let overrides: [String: CalendarOwner] = ["A=B:1": .child("finley"), "c2": .grownUps, "c3": .family]
        XCTAssertEqual(CalendarOwnership.decode(CalendarOwnership.encode(overrides)), overrides)
    }
}

final class ShoppingTests: XCTestCase {
    func testSections() {
        XCTAssertEqual(GrocerySection.classify("Frozen peas"), .frozen)
        XCTAssertEqual(GrocerySection.classify("Peanut butter"), .pantry)
        XCTAssertEqual(GrocerySection.classify("Ribeye steak"), .meat)
        XCTAssertEqual(GrocerySection.classify("Bell pepper"), .produce)
        XCTAssertEqual(GrocerySection.classify("Black pepper"), .pantry)
        XCTAssertEqual(GrocerySection.classify("Aluminum foil"), .household)
        XCTAssertEqual(GrocerySection.classify("Eggs"), .dairy)
        XCTAssertEqual(GrocerySection.classify("Watermelon"), .produce)
        XCTAssertEqual(GrocerySection.classify("Hamburger buns"), .bakery)
        XCTAssertEqual(GrocerySection.classify("Birthday candles"), .other)
    }

    func testIngredientParsing() {
        XCTAssertEqual(IngredientParser.parse("2 lb potatoes").title, "potatoes")
        XCTAssertEqual(IngredientParser.parse("2 lb potatoes").quantity, "2 lb")
        XCTAssertEqual(IngredientParser.parse("1/2 cup of sugar").title, "sugar")
        XCTAssertEqual(IngredientParser.parse("1/2 cup of sugar").quantity, "1/2 cup")
        XCTAssertEqual(IngredientParser.parse("3 avocados").quantity, "3")
        XCTAssertEqual(IngredientParser.parse("Eggs").title, "Eggs")
        XCTAssertEqual(IngredientParser.parse("Eggs").quantity, "")
        XCTAssertEqual(IngredientParser.parse("7up").title, "7up")
    }

    func testLinesDropBulletsAndBlanks() {
        XCTAssertEqual(IngredientParser.lines("- tortillas\n\n• cheese\n  salsa  "), ["tortillas", "cheese", "salsa"])
    }

    func testMissingSkipsOpenItemsButReaddsBoughtOnes() {
        let items = [
            ShoppingItem(id: "1", title: "Tortillas", quantity: "", isDone: false),
            ShoppingItem(id: "2", title: "Cheese", quantity: "", isDone: true),
        ]
        let missing = IngredientParser.missing(["tortilla", "cheese", "2 cans black beans", "black beans"], from: items)
        XCTAssertEqual(missing.map(\.title), ["cheese", "black beans"])
        XCTAssertEqual(missing.last?.quantity, "2 cans")
    }
}

final class MealDayTests: XCTestCase {
    func testKeyRoundTrips() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        let d = cal.date(from: DateComponents(year: 2027, month: 3, day: 9))!
        XCTAssertEqual(MealDay.key(for: d, calendar: cal), "2027-03-09")
        XCTAssertEqual(MealDay.date(for: "2027-03-09", calendar: cal), d)
        XCTAssertNil(MealDay.date(for: "nope"))
    }

    func testRecentMealsAreDistinctAndNewestFirst() {
        let old = PlannedMeal(dayKey: "2026-12-01", slot: .dinner, title: "Tacos")
        old.updatedAt = Date(timeIntervalSince1970: 100)
        let newer = PlannedMeal(dayKey: "2026-12-08", slot: .dinner, title: "tacos ", ingredientsText: "tortillas")
        newer.updatedAt = Date(timeIntervalSince1970: 200)
        let lunch = PlannedMeal(dayKey: "2026-12-08", slot: .lunch, title: "Soup")
        lunch.updatedAt = Date(timeIntervalSince1970: 300)
        let recent = MealDay.recentMeals([old, newer, lunch], slot: .dinner)
        XCTAssertEqual(recent.count, 1)
        XCTAssertEqual(recent.first?.ingredientsText, "tortillas")
        XCTAssertEqual(MealDay.recentMeals([old, newer, lunch]).map(\.title), ["Soup", "tacos "])
    }
}
