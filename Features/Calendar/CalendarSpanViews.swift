import FamilyCore
import SwiftUI

/// Callbacks every layout shares.
struct HubActions {
    var openDay: (Date) -> Void
    var openMeal: (Date, MealSlot) -> Void
    var openItem: (HubItem) -> Void
}

// MARK: Day

struct CalendarDayLayout: View {
    let day: HubDay
    let actions: HubActions

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("Meals") {
                MealStrip(day: day, style: .full) { actions.openMeal(day.date, $0) }
            }
            if !day.allDayEvents.isEmpty {
                section("All day") {
                    ForEach(day.allDayEvents) { item in
                        HubItemRow(item: item, onTap: { actions.openItem(item) })
                    }
                }
            }
            section("Schedule") {
                if day.timedItems.isEmpty {
                    Text("Nothing scheduled.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(day.timedItems) { item in
                        HubItemRow(item: item, onTap: { actions.openItem(item) })
                    }
                }
            }
            if !day.choreItems.isEmpty {
                section("Chores") {
                    ForEach(day.choreItems) { item in
                        HubItemRow(item: item, onTap: { actions.openItem(item) })
                    }
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(.caption, design: .rounded).weight(.bold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

// MARK: Week

struct CalendarWeekLayout: View {
    let days: [HubDay]
    let useColumns: Bool
    let actions: HubActions

    var body: some View {
        if useColumns {
            columns
        } else {
            list
        }
    }

    /// iPad / Mac: seven side-by-side day columns, Sunday first.
    private var columns: some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(days) { day in
                VStack(alignment: .leading, spacing: 6) {
                    Button { actions.openDay(day.date) } label: {
                        columnHeader(day)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(HubFormat.dayLong.string(from: day.date))\(day.isToday ? ", today" : ""). Open day")

                    MealStrip(day: day, style: .compact) { actions.openMeal(day.date, $0) }

                    ForEach(day.eventItems) { item in
                        HubItemChip(item: item, onTap: { actions.openItem(item) })
                    }
                    ForEach(day.choreGroups) { group in
                        ChoreSummaryChip(group: group, onTap: { actions.openDay(day.date) })
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .top)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(day.isToday ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.04))
                )
            }
        }
    }

    private func columnHeader(_ day: HubDay) -> some View {
        VStack(spacing: 2) {
            Text(HubFormat.weekdayShort.string(from: day.date).uppercased())
                .font(.system(.caption, design: .rounded).weight(.bold))
                .foregroundStyle(day.isToday ? Color.accentColor : .secondary)
            Text(HubFormat.dayNumber.string(from: day.date))
                .font(.title3.weight(.semibold))
                .foregroundStyle(day.isToday ? Color.white : Color.primary)
                .frame(minWidth: 36, minHeight: 36)
                .background(Circle().fill(day.isToday ? Color.accentColor : Color.clear))
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }

    /// iPhone and the largest text sizes: one day after another.
    private var list: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(days) { day in
                VStack(alignment: .leading, spacing: 8) {
                    Button { actions.openDay(day.date) } label: {
                        HStack {
                            Text(dayTitle(day))
                                .font(.headline)
                                .foregroundStyle(day.isToday ? Color.accentColor : Color.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(dayTitle(day)). Open day")

                    MealStrip(day: day, style: .full) { actions.openMeal(day.date, $0) }

                    ForEach(day.eventItems) { item in
                        HubItemRow(item: item, onTap: { actions.openItem(item) })
                    }
                    if !day.choreGroups.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { choreChips(day) }
                            VStack(spacing: 8) { choreChips(day) }
                        }
                    }
                }
                .id(day.date)
            }
        }
    }

    @ViewBuilder private func choreChips(_ day: HubDay) -> some View {
        ForEach(day.choreGroups) { group in
            ChoreSummaryChip(group: group, onTap: { actions.openDay(day.date) })
                .frame(minHeight: 44)
        }
    }

    private func dayTitle(_ day: HubDay) -> String {
        let text = HubFormat.dayLong.string(from: day.date)
        return day.isToday ? "Today · \(text)" : text
    }
}

// MARK: Month

struct CalendarMonthLayout: View {
    let days: [HubDay]
    let month: Date
    @Binding var selected: Date
    let roomy: Bool
    let actions: HubActions

    @Environment(\.dynamicTypeSize) private var typeSize

    private var calendar: Calendar { CalendarRange.sundayCalendar() }
    private let grid = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if typeSize.isAccessibilitySize {
                accessibleList
            } else {
                monthGrid
            }
            if let day = days.first(where: { calendar.isDate($0.date, inSameDayAs: selected) }) {
                Divider()
                Text(HubFormat.dayLong.string(from: day.date))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                CalendarDayLayout(day: day, actions: actions)
            }
        }
    }

    private var monthGrid: some View {
        VStack(spacing: 4) {
            LazyVGrid(columns: grid, spacing: 4) {
                ForEach(days.prefix(7)) { day in
                    Text(HubFormat.weekdayShort.string(from: day.date).uppercased())
                        .font(.system(.caption2, design: .rounded).weight(.bold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            LazyVGrid(columns: grid, spacing: 4) {
                ForEach(days) { day in
                    cell(day)
                }
            }
        }
    }

    private func cell(_ day: HubDay) -> some View {
        let inMonth = calendar.isDate(day.date, equalTo: month, toGranularity: .month)
        let isSelected = calendar.isDate(day.date, inSameDayAs: selected)
        let mealCount = day.meals.count
        return Button {
            selected = day.date
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 2) {
                    Text(HubFormat.dayNumber.string(from: day.date))
                        .font(.subheadline.weight(day.isToday ? .bold : .regular))
                        .foregroundStyle(day.isToday ? Color.white : (inMonth ? Color.primary : Color.secondary))
                        .frame(minWidth: 26, minHeight: 26)
                        .background(Circle().fill(day.isToday ? Color.accentColor : Color.clear))
                    Spacer(minLength: 0)
                    if mealCount > 0 {
                        Image(systemName: "fork.knife")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                    }
                }
                if roomy {
                    ForEach(day.eventItems.prefix(3)) { item in
                        HubItemChip(item: item, showsTime: false, lineLimit: 1)
                    }
                    if day.eventItems.count > 3 {
                        Text("+\(day.eventItems.count - 3) more")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    HStack(spacing: 3) {
                        ForEach(day.eventItems.prefix(4)) { item in
                            Circle().fill(item.color).frame(width: 7, height: 7)
                        }
                    }
                    .accessibilityHidden(true)
                }
                Spacer(minLength: 0)
            }
            .padding(4)
            .frame(maxWidth: .infinity, minHeight: roomy ? 110 : 56, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(inMonth ? Color.secondary.opacity(0.06) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
            )
            .contentShape(Rectangle())
            .opacity(inMonth ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(cellLabel(day, mealCount: mealCount))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func cellLabel(_ day: HubDay, mealCount: Int) -> String {
        var parts = [HubFormat.dayLong.string(from: day.date)]
        if day.isToday { parts.append("today") }
        let events = day.eventItems.count
        parts.append(events == 0 ? "no events" : "\(events) event\(events == 1 ? "" : "s")")
        let chores = day.items.count - events
        if chores > 0 { parts.append("\(chores) chore\(chores == 1 ? "" : "s")") }
        if mealCount > 0 { parts.append("\(mealCount) meal\(mealCount == 1 ? "" : "s") planned") }
        return parts.joined(separator: ", ")
    }

    /// At the largest text sizes a 7-wide grid can't hold a readable number, so
    /// the month becomes a list of the days that have something on them.
    private var accessibleList: some View {
        VStack(alignment: .leading, spacing: 8) {
            let busy = days.filter { calendar.isDate($0.date, equalTo: month, toGranularity: .month) && (!$0.items.isEmpty || !$0.meals.isEmpty) }
            if busy.isEmpty {
                Text("Nothing planned this month.").foregroundStyle(.secondary)
            }
            ForEach(busy) { day in
                Button {
                    selected = day.date
                } label: {
                    HStack {
                        Text(HubFormat.dayLong.string(from: day.date)).font(.body.weight(.semibold))
                        Spacer()
                        Text("\(day.items.count + day.meals.count)").foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(cellLabel(day, mealCount: day.meals.count))
            }
        }
    }
}
