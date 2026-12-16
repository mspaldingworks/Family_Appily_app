import FamilyCore
import SwiftData
import SwiftUI

// MARK: Item row (Day view, lists)

/// A full-width row for one chore or event: colour bar, title, time and whose.
struct HubItemRow: View {
    let item: HubItem
    var onTap: (() -> Void)?

    var body: some View {
        Button {
            onTap?()
        } label: {
            HStack(spacing: 12) {
                Capsule().fill(item.color).frame(width: 6).frame(minHeight: 36)
                    .accessibilityHidden(true)
                if let symbol = item.symbol {
                    Image(systemName: symbol)
                        .font(.body)
                        .foregroundStyle(item.color)
                        .frame(minWidth: 24)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                OwnerBadge(item: item, size: 24)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(item.color.opacity(0.12)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onTap == nil)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.accessibilityText)
    }

    private var subtitle: String {
        var parts: [String] = []
        switch item.kind {
        case .chore(let occ):
            parts.append("Chore · \(occ.ticketValue) ticket\(occ.ticketValue == 1 ? "" : "s")")
        case .event(let event):
            parts.append(event.isAllDay
                ? "All day"
                : "\(HubFormat.time.string(from: event.start)) – \(HubFormat.time.string(from: event.end))")
            if let location = event.location { parts.append(location) }
        }
        if let name = item.ownerName { parts.append(name) }
        return parts.joined(separator: " · ")
    }
}

// MARK: Item chip (Week columns, Month cells)

/// A compact tile for narrow columns: tinted card, colour edge, title, time.
struct HubItemChip: View {
    let item: HubItem
    var showsTime = true
    /// nil wraps the whole title (week columns); month cells pass 1.
    var lineLimit: Int?
    var onTap: (() -> Void)?

    var body: some View {
        if let onTap {
            Button(action: onTap) { face }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(item.accessibilityText)
        } else {
            // Inside a month cell, which is itself the button: no nested button.
            face
                .accessibilityElement(children: .combine)
                .accessibilityLabel(item.accessibilityText)
        }
    }

    private var face: some View {
        HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                if showsTime, item.start != nil {
                    Text(item.timeText)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    if let symbol = item.symbol {
                        Image(systemName: symbol).font(.caption2).accessibilityHidden(true)
                    }
                    Text(item.title)
                        .font(.caption)
                        .lineLimit(lineLimit)
                        .fixedSize(horizontal: false, vertical: lineLimit == nil)
                        .multilineTextAlignment(.leading)
                }
                .foregroundStyle(.primary)
            }
            Spacer(minLength: 0)
            OwnerBadge(item: item, size: 16)
        }
        .padding(.vertical, 5)
        .padding(.leading, 7)
        .padding(.trailing, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(item.color.opacity(0.16))
        )
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 8)
                .fill(item.color)
                .frame(width: 4)
        }
        .contentShape(Rectangle())
    }
}

// MARK: Chore summary chip

/// "F · 3 chores" in the kid's colour. Tapping opens the day, where every
/// chore is listed.
struct ChoreSummaryChip: View {
    let group: ChoreGroup
    var onTap: (() -> Void)?

    var body: some View {
        Button {
            onTap?()
        } label: {
            HStack(spacing: 5) {
                InitialBadge(initial: group.initial, ink: group.ink, size: 18)
                Image(systemName: "checklist")
                    .font(.caption2)
                    .accessibilityHidden(true)
                // The word drops when a narrow week column can't fit it whole.
                ViewThatFits(in: .horizontal) {
                    Text(group.countText).font(.caption).fixedSize()
                    Text("\(group.items.count)").font(.caption.weight(.semibold)).fixedSize()
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.primary)
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(group.color, style: StrokeStyle(lineWidth: 1.5, dash: [4, 2]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onTap == nil)
        .accessibilityLabel("\(group.name): \(group.countText). \(group.items.map(\.title).joined(separator: ", "))")
    }
}

// MARK: Meal strip

/// The day's four meals. `.full` is a row of four tiles (a column at the
/// largest text sizes); `.compact` lists just the planned meals plus an add
/// button, for a narrow week column.
struct MealStrip: View {
    enum Style { case full, compact }

    let day: HubDay
    var style: Style = .full
    let onTap: (MealSlot) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        switch style {
        case .full: full
        case .compact: compact
        }
    }

    @ViewBuilder private var full: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 8) { tiles(MealSlot.allCases) }
        } else {
            // Four across when the words fit whole, otherwise two by two.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 8) { tiles(MealSlot.allCases) }
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow { tiles([.breakfast, .lunch]) }
                    GridRow { tiles([.dinner, .snack]) }
                }
            }
        }
    }

    @ViewBuilder private func tiles(_ slots: [MealSlot]) -> some View {
        ForEach(slots) { slot in tile(slot) }
    }

    private func tile(_ slot: MealSlot) -> some View {
        let meal = day.meals[slot]
        return Button {
            onTap(slot)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label(slot.title, systemImage: slot.sfSymbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
                Text(meal?.title ?? "Add")
                    .font(.subheadline)
                    .fontWeight(meal == nil ? .regular : .semibold)
                    .foregroundStyle(meal == nil ? Color.accentColor : Color.primary)
                    .multilineTextAlignment(.leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(meal == nil ? Color.secondary.opacity(0.06) : Color.orange.opacity(0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(meal == nil ? 0.25 : 0), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(meal.map { "\(slot.title): \($0.title). Edit" } ?? "Add \(slot.title.lowercased())")
    }

    @ViewBuilder private var compact: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(MealSlot.allCases) { slot in
                if let meal = day.meals[slot] {
                    Button {
                        onTap(slot)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Image(systemName: slot.sfSymbol)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .accessibilityHidden(true)
                            Text(meal.title)
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                                .foregroundStyle(.primary)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.12)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(slot.title): \(meal.title). Edit")
                }
            }
            if let open = MealSlot.allCases.first(where: { day.meals[$0] == nil }) {
                Button {
                    onTap(open)
                } label: {
                    Label("Meal", systemImage: "plus")
                        .font(.caption)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Plan a meal for \(HubFormat.dayLong.string(from: day.date))")
            }
        }
    }
}

// MARK: Person filter

/// "Everyone" plus one chip per person, each with their avatar and name, so a
/// child can tap their own face and see only what's theirs (plus family things).
struct PersonFilterBar: View {
    let people: [HubPerson]
    @Binding var selection: CalendarOwner?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(people) { person in
                    chip(person)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show calendar for")
    }

    private func chip(_ person: HubPerson) -> some View {
        let isSelected = selection == person.owner
        return Button {
            selection = person.owner
        } label: {
            HStack(spacing: 8) {
                avatar(person)
                Text(person.name)
                    .font(.subheadline.weight(isSelected ? .bold : .regular))
                    .foregroundStyle(.primary)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 14)
            .frame(minHeight: 60)
            .background(
                Capsule().fill(isSelected ? person.color.opacity(0.22) : Color.secondary.opacity(0.08))
            )
            .overlay(
                Capsule().strokeBorder(isSelected ? person.color : Color.clear, lineWidth: 2)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(person.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private func avatar(_ person: HubPerson) -> some View {
        if let child = person.child {
            ChildAvatarView(child: child, size: 44)
        } else {
            // Fixed size: it sits in a fixed 44-point circle and is decorative.
            Image(systemName: person.owner == nil ? "person.3.fill" : "person.2.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(person.color))
                .accessibilityHidden(true)
        }
    }
}
