import FamilyCore
import SwiftUI

/// The family shopping list, kept in a Reminders list the adult picks (her
/// choice, 2026-12-16), grouped by store section. Anyone can check items off
/// (tap again to undo); adding asks for an adult, like every other change (§4).
/// Shown beside the calendar on iPad and Mac, as a sheet on iPhone.
struct ShoppingListView: View {
    /// Runs `action` once an adult has confirmed (Face ID / passcode).
    let asAdult: (String, @escaping () -> Void) -> Void
    /// Closes the list. Shown as a Done button where the list is a sheet
    /// (iPhone), so closing never depends on a swipe (§3.1).
    var onClose: (() -> Void)?

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    @AppStorage("shopping.listID") private var listID = ""
    @AppStorage("shopping.listTitle") private var listTitle = ""

    @State private var service = RemindersShoppingService()
    @State private var access: RemindersShoppingService.Access = .notDetermined
    @State private var lists: [ShoppingListSource] = []
    @State private var list: ShoppingListSource?
    @State private var items: [ShoppingItem] = []
    @State private var newTitle = ""
    @State private var newQuantity = ""
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field { case title, quantity }

    var body: some View {
        NavigationStack {
            Group {
                switch access {
                case .notDetermined: connect
                case .denied: denied
                case .granted:
                    if let list { listBody(list) } else { chooser }
                }
            }
            .navigationTitle(list?.title ?? "Shopping")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if access == .granted, list != nil, !lists.isEmpty {
                    ToolbarItem(placement: .automatic) { listMenu }
                }
                #if os(iOS)
                if sizeClass == .compact, let onClose {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: onClose)
                    }
                }
                #endif
            }
        }
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: EventKitCalendarService.storeChanged)) { _ in
            Task { await refresh() }
        }
    }

    // MARK: States

    /// The in-app explanation that comes before the system prompt (§5).
    private var connect: some View {
        VStack(spacing: 14) {
            Image(systemName: "cart.fill")
                .font(.largeTitle)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("Shopping list")
                .font(.title2.weight(.semibold))
            Text("Kept in Apple Reminders, so Siri and anyone you share the list with can add to it.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                Task {
                    access = await service.requestAccess()
                    await refresh()
                }
            } label: {
                Text("Connect Reminders").frame(minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var denied: some View {
        ContentUnavailableView(
            "Reminders is off",
            systemImage: "cart",
            description: Text("Turn on Reminders for Family Appily in Settings.")
        )
    }

    /// First run: pick an existing list, or make "Groceries".
    private var chooser: some View {
        List {
            Section {
                Button {
                    asAdult("Make a shopping list in Reminders") { makeList() }
                } label: {
                    Label("Make a “Groceries” list", systemImage: "plus.circle.fill")
                        .frame(minHeight: 44)
                }
            } footer: {
                Text("Or pick a list you already use.")
            }
            if !lists.isEmpty {
                Section("Your Reminders lists") {
                    ForEach(lists) { source in
                        Button {
                            choose(source)
                        } label: {
                            HStack {
                                Circle()
                                    .fill(source.color.map(Color.init(rgba:)) ?? .secondary)
                                    .frame(width: 12, height: 12)
                                    .accessibilityHidden(true)
                                Text(source.title).foregroundStyle(.primary)
                                Spacer()
                                Text(source.accountTitle).font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Use \(source.title)")
                    }
                }
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
    }

    private func listBody(_ list: ShoppingListSource) -> some View {
        let open = items.filter { !$0.isDone }
        let done = items.filter(\.isDone)
        let sections = GrocerySection.allCases.compactMap { section -> (GrocerySection, [ShoppingItem])? in
            let inSection = open.filter { $0.section == section }
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            return inSection.isEmpty ? nil : (section, inSection)
        }
        return List {
            Text(list.title)
                .font(.title2.weight(.bold))
                .listRowBackground(Color.clear)
                .accessibilityAddTraits(.isHeader)
            if open.isEmpty {
                Text("All done. Add what you need below.")
                    .foregroundStyle(.secondary)
            }
            ForEach(sections, id: \.0) { section, rows in
                Section {
                    ForEach(rows) { item in row(item) }
                } header: {
                    Label("\(section.title) (\(rows.count))", systemImage: section.sfSymbol)
                }
            }
            if !done.isEmpty {
                Section("In the cart (\(done.count))") {
                    ForEach(done) { item in row(item) }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { addBar(list) }
    }

    private func row(_ item: ShoppingItem) -> some View {
        Button {
            toggle(item)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(item.isDone ? Color.green : Color.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.body.weight(item.isDone ? .regular : .semibold))
                        .foregroundStyle(item.isDone ? .secondary : .primary)
                    if !item.quantity.isEmpty {
                        Text(item.quantity)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.quantity.isEmpty ? item.title : "\(item.title), \(item.quantity)")
        .accessibilityValue(item.isDone ? "in the cart" : "still needed")
        .accessibilityHint(item.isDone ? "Tap to put back on the list" : "Tap to check off")
    }

    private func addBar(_ list: ShoppingListSource) -> some View {
        VStack(spacing: 6) {
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { addFields }
                VStack(spacing: 8) { addFields }
            }
        }
        .padding()
        .background(.bar)
    }

    @ViewBuilder private var addFields: some View {
        TextField("Add item", text: $newTitle)
            .textFieldStyle(.roundedBorder)
            .focused($focus, equals: .title)
            .submitLabel(.next)
            .onSubmit { focus = .quantity }
        TextField("How much", text: $newQuantity)
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 90, maxWidth: 140)
            .focused($focus, equals: .quantity)
            .submitLabel(.done)
            .onSubmit(addTapped)
        Button(action: addTapped) {
            Label("Add", systemImage: "plus")
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
        .accessibilityLabel("Add to \(list?.title ?? "list")")
    }

    private var listMenu: some View {
        Menu {
            ForEach(lists) { source in
                Button(source.title) { choose(source) }
            }
        } label: {
            Label("Switch list", systemImage: "list.bullet")
        }
    }

    // MARK: Actions

    @MainActor private func refresh() async {
        access = service.access
        guard access == .granted else { return }
        lists = service.lists()
        list = listID.isEmpty && listTitle.isEmpty ? nil : service.resolveList(id: listID, title: listTitle)
        if let list {
            if list.id != listID { listID = list.id }
            items = await service.items(listID: list.id)
        } else {
            items = []
        }
    }

    private func choose(_ source: ShoppingListSource) {
        listID = source.id
        listTitle = source.title
        Task { await refresh() }
    }

    private func makeList() {
        do {
            let made = try service.createList(named: "Groceries")
            choose(made)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func toggle(_ item: ShoppingItem) {
        service.setDone(!item.isDone, itemID: item.id)
        AccessibilityNotification.Announcement(item.isDone ? "\(item.title) back on the list" : "\(item.title) checked off").post()
        Task { await refresh() }
    }

    private func addTapped() {
        guard let list else { return }
        let title = newTitle
        let quantity = newQuantity
        asAdult("Add to the shopping list") {
            do {
                try service.add(title: title, quantity: quantity, listID: list.id)
                newTitle = ""
                newQuantity = ""
                error = nil
                focus = .title
                Task { await refresh() }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
