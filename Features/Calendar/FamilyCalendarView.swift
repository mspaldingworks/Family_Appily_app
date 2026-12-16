import FamilyCore
import SwiftData
import SwiftUI

/// The family calendar hub (CLAUDE.md §6), laid out like a family wall
/// calendar: a row of people to filter by, Day / Week / Month, every event in
/// its person's colour, each day's meals, and the shopping list alongside.
///
/// Calendars come through EventKit, so the family's Google calendars arrive via
/// the Google account on the device and nothing leaves Apple's ecosystem (§5).
/// Kids' chores render straight from SwiftData, so the screen is useful before
/// calendar access is granted. Meals are SwiftData too (`PlannedMeal`); the
/// shopping list is a Reminders list (`ShoppingListView`).
struct FamilyCalendarView: View {
    @Query(sort: \Child.name) private var children: [Child]
    @Query private var assignments: [ChoreAssignment]
    @Query private var chores: [Chore]
    @Query private var choreCards: [ChoreCard]
    @Query private var familySettings: [FamilySettings]
    @Query private var meals: [PlannedMeal]

    @Environment(\.modelContext) private var modelContext
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.adultGateRequired) private var adultGateRequired
    @Environment(\.scenePhase) private var scenePhase

    @State private var service = EventKitCalendarService()
    @State private var access: EventKitCalendarService.Access = .notDetermined
    @State private var events: [CalendarEventItem] = []
    @State private var sources: [CalendarSource] = []
    @State private var lastSync: ChoreSyncSummary?
    @StateObject private var gate = AdultGate()

    @AppStorage("familyCalendar.span") private var spanRaw = CalendarSpan.week.rawValue
    @AppStorage("familyCalendar.person") private var personKey = ""
    @AppStorage("familyCalendar.hiddenIDs") private var hiddenIDsCSV = ""
    @AppStorage("familyCalendar.owners") private var ownersText = ""
    @AppStorage("familyCalendar.writeThrough") private var writeThroughEnabled = false

    @State private var anchor = Date()
    @State private var showShopping = false
    @State private var showSources = false
    @State private var eventRequest: EventRequest?
    @State private var mealRequest: MealRequest?
    @State private var detailItem: HubItem?
    @State private var undo: UndoNote?
    /// The calendar's own width, which shrinks when the shopping list is open
    /// beside it; seven columns need about 700 points to stay readable.
    @State private var contentWidth: CGFloat = 0

    private var span: CalendarSpan { CalendarSpan(rawValue: spanRaw) ?? .week }
    private var spanBinding: Binding<CalendarSpan> {
        Binding(get: { span }, set: { spanRaw = $0.rawValue })
    }
    private var personFilter: CalendarOwner? { CalendarOwner(storageKey: personKey) }
    private var personBinding: Binding<CalendarOwner?> {
        Binding(get: { personFilter }, set: { personKey = $0?.storageKey ?? "" })
    }

    /// Wide enough for seven side-by-side columns and roomy month cells.
    private var isRoomy: Bool {
        guard !typeSize.isAccessibilitySize, contentWidth >= 700 else { return false }
        #if os(iOS)
        return sizeClass == .regular
        #else
        return true
        #endif
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PersonFilterBar(people: people, selection: personBinding)
                        .padding(.horizontal, -16)

                    if access != .granted { connectBanner }
                    if writeThroughEnabled, let sync = lastSync, !sync.skippedChildren.isEmpty {
                        writeThroughWarning(sync.skippedChildren)
                    }

                    Picker("View", selection: spanBinding) {
                        ForEach(CalendarSpan.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Calendar view")

                    navigator

                    content
                }
                .padding()
                // Room for the bottom bar so the last row isn't hidden behind it.
                .padding(.bottom, 8)
            }
            .onAppear { scrollToToday(reader) }
            .onChange(of: spanRaw) { _, _ in scrollToToday(reader) }
            .onChange(of: isRoomy) { _, _ in scrollToToday(reader) }
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { contentWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in contentWidth = width }
            }
        }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .navigationTitle("Calendar")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .inspector(isPresented: $showShopping) {
            ShoppingListView(asAdult: asAdult, onClose: { showShopping = false })
                .inspectorColumnWidth(min: 280, ideal: 340, max: 440)
        }
        .sheet(isPresented: $showSources, onDismiss: { Task { await reload() } }) {
            CalendarSourcesView(
                sources: sources,
                children: children,
                hiddenIDsCSV: $hiddenIDsCSV,
                ownersText: $ownersText,
                writeThroughEnabled: $writeThroughEnabled
            )
        }
        .sheet(item: $eventRequest) { request in
            EventEditorSheet(request: request, sources: sources, service: service) { id, title, source in
                undo = .event(id: id, title: title, calendar: source.accountKind == .google ? "Google" : source.title)
                Task { await reload() }
            }
        }
        .sheet(item: $mealRequest) { request in
            MealEditorSheet(request: request, allMeals: meals, onRemove: removeMeal)
        }
        .sheet(item: $detailItem) { item in
            EventDetailSheet(item: item, source: eventSource(item))
        }
        .task {
            access = service.access
            if access == .granted { await reload(); syncChoreEvents() }
        }
        .onChange(of: anchor) { _, _ in Task { await reload() } }
        .onChange(of: spanRaw) { _, _ in Task { await reload() } }
        .onAppear { syncChoreEvents() }
        .onChange(of: writeThroughEnabled) { _, _ in syncChoreEvents() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { gate.lock() } }
        .onReceive(NotificationCenter.default.publisher(for: EventKitCalendarService.storeChanged)) { _ in
            Task { await reload() }
        }
        #if os(macOS)
        .background {
            // ⌘N adds an event, ⌘⇧N a shopping item (§3.8).
            Button("New Event") { addEvent(on: anchor) }
                .keyboardShortcut("n", modifiers: .command)
                .hidden()
            Button("New Shopping Item") { showShopping = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .hidden()
        }
        #endif
    }

    // MARK: Layout pieces

    private var navigator: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { navigatorButtons(title: true) }
            VStack(alignment: .leading, spacing: 8) {
                Text(rangeTitle).font(.title3.weight(.semibold))
                HStack(spacing: 8) { navigatorButtons(title: false) }
            }
        }
    }

    @ViewBuilder private func navigatorButtons(title: Bool) -> some View {
        Button { anchor = CalendarRange.step(anchor, span: span, by: -1) } label: {
            Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Previous \(span.title.lowercased())")
        if title {
            Text(rangeTitle)
                .font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
        }
        Button { anchor = CalendarRange.step(anchor, span: span, by: 1) } label: {
            Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Next \(span.title.lowercased())")
        if !title { Spacer() }
        Button("Today") { anchor = Date() }
            .buttonStyle(.bordered)
            .frame(minHeight: 44)
            .disabled(showsToday)
    }

    @ViewBuilder private var content: some View {
        let days = buildDays()
        let actions = HubActions(
            openDay: { date in anchor = date; spanRaw = CalendarSpan.day.rawValue },
            openMeal: { date, slot in planMeal(on: date, slot: slot) },
            openItem: { item in detailItem = item }
        )
        switch span {
        case .day:
            if let day = days.first {
                CalendarDayLayout(day: day, actions: actions)
            }
        case .week:
            CalendarWeekLayout(days: days, useColumns: isRoomy, actions: actions)
        case .month:
            CalendarMonthLayout(days: days, month: anchor, selected: $anchor, roomy: isRoomy, actions: actions)
        }
    }

    /// The one primary action, in the bottom third (§3.1, §3.5): Add, with the
    /// three kinds of thing inside it. Undo sits just above after a change.
    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let undo { undoBanner(undo) }
            Menu {
                Button { addEvent(on: anchor) } label: { Label("Event", systemImage: "calendar.badge.plus") }
                Button { planMeal(on: anchor, slot: firstOpenSlot(on: anchor)) } label: { Label("Meal", systemImage: "fork.knife") }
                Button { showShopping = true } label: { Label("Shopping item", systemImage: "cart.badge.plus") }
            } label: {
                Label("Add", systemImage: "plus")
                    .font(.headline)
                    .frame(maxWidth: 420, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel("Add an event, meal, or shopping item")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button { showShopping.toggle() } label: {
                Label("Shopping list", systemImage: "cart")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button { showSources = true } label: {
                Label("Calendars", systemImage: "calendar.badge.checkmark")
            }
            .disabled(access != .granted)
        }
    }

    @ViewBuilder private var connectBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Your Google and family calendars", systemImage: "calendar.badge.plus")
                .font(.headline)
            if access == .notDetermined {
                Text("Read from the calendars on this device. You choose which.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("Connect calendars") {
                    Task {
                        access = await service.requestAccess()
                        if access == .granted {
                            await reload()
                            syncChoreEvents()
                            showSources = true
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)
            } else {
                Text("Calendar access is off. Turn it on in Settings. Chores and meals still show.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.accentColor.opacity(0.12)))
    }

    private func writeThroughWarning(_ kids: [ChildID]) -> some View {
        let names = kids.map { id in children.first { $0.id == id.rawValue }?.name ?? id.rawValue.capitalized }
            .joined(separator: ", ")
        return Label("Add a calendar named \(names) to this device to sync their chores.", systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func undoBanner(_ note: UndoNote) -> some View {
        HStack(spacing: 12) {
            Text(note.message)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Undo") { performUndo(note) }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
            Button { undo = nil } label: {
                Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.12)))
        .frame(maxWidth: 520)
    }

    /// On a phone the week is a long list starting Sunday; open it at today.
    private func scrollToToday(_ reader: ScrollViewProxy) {
        guard span == .week, !isRoomy else { return }
        let today = Calendar.current.startOfDay(for: .now)
        guard visibleDays.contains(today) else { return }
        DispatchQueue.main.async { reader.scrollTo(today, anchor: .top) }
    }

    // MARK: People

    private var people: [HubPerson] {
        var result = [HubPerson(owner: nil, name: "Everyone", color: .accentColor, child: nil)]
        for child in children {
            result.append(HubPerson(owner: .child(child.id), name: child.name, color: ChildTheme.theme(for: child).dotFill, child: child))
        }
        result.append(HubPerson(owner: .grownUps, name: "Grown-ups", color: .gray, child: nil))
        return result
    }

    private var childNames: [(id: String, name: String)] { children.map { ($0.id, $0.name) } }

    // MARK: Data

    private var settings: FamilySettings? { familySettings.first }

    private var rotationEpoch: Date? {
        guard let iso = settings?.rotationEpochISO8601, !iso.isEmpty else { return nil }
        return ISO8601DateFormatter().date(from: iso)
    }

    private var visibleDays: [Date] { CalendarRange.days(for: span, anchor: anchor) }
    private var visibleInterval: DateInterval { CalendarRange.interval(for: span, anchor: anchor) }

    private var showsToday: Bool {
        visibleDays.contains { Calendar.current.isDateInToday($0) } && (span != .month || Calendar.current.isDateInToday(anchor))
    }

    private var rangeTitle: String {
        switch span {
        case .day:
            let text = HubFormat.dayLong.string(from: anchor)
            return Calendar.current.isDateInToday(anchor) ? "Today · \(text)" : text
        case .week:
            guard let first = visibleDays.first, let last = visibleDays.last else { return "" }
            return "\(HubFormat.monthDay.string(from: first)) – \(HubFormat.monthDay.string(from: last))"
        case .month:
            return HubFormat.monthYear.string(from: anchor)
        }
    }

    private func occurrences(in interval: DateInterval) -> [ChoreOccurrence] {
        let recurring = ChoreCalendarProjector.occurrences(
            in: interval,
            children: children.compactMap(\.childID),
            assignments: assignments,
            chores: chores,
            rotationEpoch: rotationEpoch,
            rotationContract: try? BundledContractSource().loadRotation(),
            weeklyTicketValue: settings?.weeklyChoreTicketValue ?? 5
        )
        .map(withCardStyle)

        // One-off, due-date chores (no recurring assignment rows) on their date.
        let calendar = Calendar.current
        let oneOff: [ChoreOccurrence] = choreCards.compactMap { card in
            guard !card.scheduleIsRecurring, let due = card.dueDate,
                  interval.contains(due), let child = ChildID(rawValue: card.childID) else { return nil }
            return ChoreOccurrence(
                id: "due|\(card.id)", childID: child, choreID: card.choreID, label: card.label,
                sfSymbol: card.sfSymbol, date: calendar.startOfDay(for: due), isRotationResolved: false,
                ticketValue: card.ticketValue, colorToken: card.colorToken
            )
        }
        return recurring + oneOff
    }

    /// Attaches each chore's card colour + ticket value, as the weekly chart shows.
    private func withCardStyle(_ occ: ChoreOccurrence) -> ChoreOccurrence {
        guard let card = choreCards.first(where: { $0.childID == occ.childID.rawValue && $0.choreID == occ.choreID }) else { return occ }
        return ChoreOccurrence(
            id: occ.id, childID: occ.childID, choreID: occ.choreID, label: occ.label,
            sfSymbol: occ.sfSymbol, date: occ.date, isRotationResolved: occ.isRotationResolved,
            ticketValue: card.ticketValue, colorToken: card.colorToken
        )
    }

    private func buildDays() -> [HubDay] {
        let cal = Calendar.current
        let interval = visibleInterval
        let overrides = CalendarOwnership.decode(ownersText)
        let childByID = Dictionary(children.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var byDay: [Date: [HubItem]] = [:]

        for occ in occurrences(in: interval) {
            let owner = CalendarOwner.child(occ.childID.rawValue)
            guard CalendarOwnership.isVisible(owner: owner, filter: personFilter) else { continue }
            let child = childByID[occ.childID.rawValue]
            let theme = ChildTheme.theme(for: occ.childID)
            let item = HubItem(
                id: "chore-\(occ.id)", kind: .chore(occ), owner: owner,
                ownerName: child?.name ?? occ.childID.rawValue.capitalized,
                color: theme.dotFill, ink: theme.textInk,
                title: occ.label, symbol: occ.sfSymbol, isAllDay: true, start: nil
            )
            byDay[cal.startOfDay(for: occ.date), default: []].append(item)
        }

        for event in events {
            let owner = CalendarOwnership.owner(
                calendarID: event.calendarID, calendarTitle: event.calendarTitle,
                overrides: overrides, children: childNames
            )
            guard CalendarOwnership.isVisible(owner: owner, filter: personFilter) else { continue }
            let calendarColor = event.color.map(Color.init(rgba:)) ?? .gray
            var color = calendarColor
            var ink = Color.primary
            var name: String?
            switch owner {
            case .child(let id):
                if let child = childByID[id] {
                    let theme = ChildTheme.theme(for: child)
                    color = theme.dotFill
                    ink = theme.textInk
                    name = child.name
                }
            case .grownUps:
                name = "Grown-ups"
                ink = .gray
            case .family:
                break
            }
            for day in CalendarRange.daysCovered(start: event.start, end: event.end, within: interval) {
                // A timed event that started on an earlier day shows as all-day-ish
                // on the days it carries into, so it sorts with the all-day items.
                let startsToday = cal.isDate(event.start, inSameDayAs: day)
                let item = HubItem(
                    id: "event-\(event.id)-\(MealDay.key(for: day))", kind: .event(event), owner: owner,
                    ownerName: name, color: color, ink: ink, title: event.title, symbol: nil,
                    isAllDay: event.isAllDay, start: event.isAllDay || !startsToday ? nil : event.start
                )
                byDay[day, default: []].append(item)
            }
        }

        let mealsByDay = Dictionary(grouping: meals, by: \.dayKey)
        return visibleDays.map { day in
            let items = (byDay[day] ?? []).sorted(by: Self.itemOrder)
            var dayMeals: [MealSlot: PlannedMeal] = [:]
            for meal in (mealsByDay[MealDay.key(for: day)] ?? []).sorted(by: { $0.updatedAt > $1.updatedAt }) where dayMeals[meal.slot] == nil {
                dayMeals[meal.slot] = meal
            }
            return HubDay(date: day, items: items, meals: dayMeals)
        }
    }

    /// All-day events, then timed events by start, then chores, so the
    /// family's real plans lead each day.
    private static func itemOrder(_ lhs: HubItem, _ rhs: HubItem) -> Bool {
        func rank(_ item: HubItem) -> Int {
            switch item.kind {
            case .chore: return 2
            case .event: return item.start == nil ? 0 : 1
            }
        }
        let (l, r) = (rank(lhs), rank(rhs))
        if l != r { return l < r }
        if let ls = lhs.start, let rs = rhs.start, ls != rs { return ls < rs }
        if lhs.ownerName != rhs.ownerName { return (lhs.ownerName ?? "") < (rhs.ownerName ?? "") }
        return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
    }

    private func eventSource(_ item: HubItem) -> CalendarSource? {
        guard case .event(let event) = item.kind else { return nil }
        return sources.first { $0.id == event.calendarID }
    }

    private func firstOpenSlot(on date: Date) -> MealSlot {
        let key = MealDay.key(for: date)
        let planned = Set(meals.filter { $0.dayKey == key }.map(\.slot))
        return MealSlot.allCases.first { !planned.contains($0) } ?? .dinner
    }

    @MainActor private func reload() async {
        guard service.access == .granted else { return }
        access = .granted
        sources = service.sources()
        let hidden = Set(hiddenIDsCSV.split(separator: ",").map(String.init))
        let visible = Set(sources.map(\.id)).subtracting(hidden)
        events = service.events(in: visibleInterval, calendarIDs: visible)
    }

    /// Writes (or, when the toggle is off, clears) each kid's chores in their
    /// own calendar. No-op unless calendar access has been granted.
    @MainActor private func syncChoreEvents() {
        guard access == .granted else { return }
        lastSync = service.syncFixedChoreEvents(
            desired: writeThroughEnabled ? ChoreEventPlanner.fixedEvents(assignments: assignments, chores: chores) : []
        )
    }

    // MARK: Actions (adult-gated, §4)

    private func asAdult(_ reason: String, _ action: @escaping () -> Void) {
        guard adultGateRequired else { action(); return }
        Task { @MainActor in
            if await gate.requestAccess(reason: reason) { action() }
        }
    }

    private func addEvent(on date: Date) {
        guard access == .granted else {
            Task {
                access = await service.requestAccess()
                if access == .granted { await reload() }
            }
            return
        }
        asAdult("Add an event to the family calendar") { eventRequest = EventRequest(date: date) }
    }

    private func planMeal(on date: Date, slot: MealSlot) {
        asAdult("Plan a meal") { mealRequest = MealRequest(date: date, slot: slot) }
    }

    private func removeMeal(_ meal: PlannedMeal) {
        let snapshot = MealSnapshot(meal)
        modelContext.delete(meal)
        try? modelContext.save()
        undo = .meal(snapshot)
    }

    private func performUndo(_ note: UndoNote) {
        switch note {
        case .meal(let snapshot):
            modelContext.insert(snapshot.restore())
            try? modelContext.save()
        case .event(let id, _, _):
            service.removeEvent(id: id)
            Task { await reload() }
        }
        undo = nil
        AccessibilityNotification.Announcement("Undone").post()
    }
}

// MARK: Undo

/// The last change that can be taken back from the banner (§3.5: undo, not a
/// confirmation dialog). It stays until dismissed or replaced; it never times out.
enum UndoNote {
    case meal(MealSnapshot)
    case event(id: String, title: String, calendar: String)

    var message: String {
        switch self {
        case .meal(let m): return "Removed \(m.title)."
        case .event(_, let title, let calendar): return "Added “\(title)” to \(calendar)."
        }
    }
}

/// A removed meal's values, so Undo can put it back exactly.
struct MealSnapshot {
    let id: String
    let dayKey: String
    let slot: MealSlot
    let title: String
    let ingredientsText: String
    let note: String

    init(_ meal: PlannedMeal) {
        id = meal.id
        dayKey = meal.dayKey
        slot = meal.slot
        title = meal.title
        ingredientsText = meal.ingredientsText
        note = meal.note
    }

    func restore() -> PlannedMeal {
        PlannedMeal(id: id, dayKey: dayKey, slot: slot, title: title, ingredientsText: ingredientsText, note: note)
    }
}

// MARK: Previews

@MainActor private func previewContainer() -> ModelContainer {
    let container = try! ModelContainer(
        for: Child.self, Chore.self, ChoreAssignment.self, ChoreCard.self, FamilySettings.self, PlannedMeal.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    let ctx = container.mainContext
    ctx.insert(Child(id: "finley", name: "Finley", motif: "pizza", cardFrame: "book",
                     primaryAvatar: "finley", alternateAvatar: nil,
                     topCornerMotif: "cap", bottomCornerMotif: "hoodie", titleColorToken: "green"))
    ctx.insert(Child(id: "maryn", name: "Maryn", motif: "penguin", cardFrame: "sign",
                     primaryAvatar: "maryn", alternateAvatar: nil,
                     topCornerMotif: "flower", bottomCornerMotif: "ice", titleColorToken: "red"))
    ctx.insert(Chore(id: "make-bed", type: .fixed, defaultLabel: "Make the bed",
                     sfSymbol: "bed.double.fill", category: nil, note: nil, ticketValue: 4))
    ctx.insert(Chore(id: "dishes", type: .fixed, defaultLabel: "Empty the dishwasher",
                     sfSymbol: "dishwasher.fill", category: nil, note: nil, ticketValue: 2))
    for weekday in [Weekday.monday, .wednesday, .friday] {
        ctx.insert(ChoreAssignment(childID: "finley", choreID: "make-bed", weekday: weekday, displayLabelOverride: nil))
        ctx.insert(ChoreAssignment(childID: "maryn", choreID: "dishes", weekday: weekday, displayLabelOverride: nil))
    }
    let today = MealDay.key(for: .now)
    ctx.insert(PlannedMeal(dayKey: today, slot: .dinner, title: "Taco night", ingredientsText: "tortillas\n1 lb ground beef\ncheddar"))
    ctx.insert(PlannedMeal(dayKey: today, slot: .breakfast, title: "Pancakes"))
    return container
}

#Preview("Family Calendar") {
    NavigationStack { FamilyCalendarView() }
        .modelContainer(previewContainer())
}

#Preview("AX5") {
    NavigationStack { FamilyCalendarView() }
        .modelContainer(previewContainer())
        .dynamicTypeSize(.accessibility5)
}

#Preview("Dark mode") {
    NavigationStack { FamilyCalendarView() }
        .modelContainer(previewContainer())
        .preferredColorScheme(.dark)
}
