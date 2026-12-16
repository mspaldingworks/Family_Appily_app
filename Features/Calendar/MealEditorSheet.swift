import FamilyCore
import SwiftData
import SwiftUI

/// What the meal sheet was opened for.
struct MealRequest: Identifiable {
    let date: Date
    let slot: MealSlot
    var id: String { "\(MealDay.key(for: date))|\(slot.rawValue)" }
}

/// Plan, change or remove one meal. Switching the slot picker loads that slot's
/// meal, so a day never ends up with two dinners. Recent meals can be reused in
/// one tap, and the ingredients can go straight onto the Reminders list.
struct MealEditorSheet: View {
    let request: MealRequest
    let allMeals: [PlannedMeal]
    /// Hands a removed meal to the calendar screen, which deletes it and offers Undo.
    let onRemove: (PlannedMeal) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    @AppStorage("shopping.listID") private var listID = ""
    @AppStorage("shopping.listTitle") private var listTitle = ""

    @State private var slot: MealSlot = .dinner
    @State private var title = ""
    @State private var ingredients = ""
    @State private var note = ""
    @State private var shopping = RemindersShoppingService()
    @State private var shoppingResult: String?
    @State private var loaded = false

    private var dayKey: String { MealDay.key(for: request.date) }

    private var existing: PlannedMeal? {
        allMeals.first { $0.dayKey == dayKey && $0.slot == slot }
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if typeSize.isAccessibilitySize {
                        slotPicker.pickerStyle(.menu)
                    } else {
                        slotPicker.pickerStyle(.segmented)
                    }
                    TextField("What's for \(slot.title.lowercased())?", text: $title)
                        .font(.title3)
                        .submitLabel(.done)
                }

                let recents = MealDay.recentMeals(allMeals, slot: nil).filter {
                    $0.title.caseInsensitiveCompare(trimmedTitle) != .orderedSame
                }
                if !recents.isEmpty && existing == nil {
                    Section("Again?") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(recents) { meal in
                                    Button(meal.title) {
                                        title = meal.title
                                        ingredients = meal.ingredientsText
                                        note = meal.note
                                    }
                                    .buttonStyle(.bordered)
                                    .frame(minHeight: 44)
                                    .accessibilityLabel("Use \(meal.title) again")
                                }
                            }
                        }
                    }
                }

                Section {
                    TextEditor(text: $ingredients)
                        .frame(minHeight: 110)
                        .accessibilityLabel("Ingredients, one per line")
                } header: {
                    Text("Ingredients")
                } footer: {
                    Text("One per line, like “2 lb potatoes”.")
                }

                Section("Note") {
                    TextField("Optional", text: $note, axis: .vertical)
                }

                Section {
                    Button {
                        addIngredientsToList()
                    } label: {
                        Label("Add ingredients to shopping list", systemImage: "cart.badge.plus")
                            .frame(minHeight: 44)
                    }
                    .disabled(IngredientParser.lines(ingredients).isEmpty)
                    if let shoppingResult {
                        Text(shoppingResult)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if let existing {
                    Section {
                        Button(role: .destructive) {
                            onRemove(existing)
                            dismiss()
                        } label: {
                            Label("Remove \(slot.title.lowercased())", systemImage: "trash")
                                .frame(minHeight: 44)
                        }
                    }
                }
            }
            .navigationTitle(HubFormat.dayLong.string(from: request.date))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
                        dismiss()
                    }
                    .disabled(trimmedTitle.isEmpty)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                slot = request.slot
                load()
            }
            .onChange(of: slot) { _, _ in
                load()
                shoppingResult = nil
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
    }

    private var slotPicker: some View {
        Picker("Meal", selection: $slot) {
            ForEach(MealSlot.allCases) { slot in
                Text(slot.title).tag(slot)
            }
        }
    }

    private func load() {
        title = existing?.title ?? ""
        ingredients = existing?.ingredientsText ?? ""
        note = existing?.note ?? ""
    }

    private func save() {
        guard !trimmedTitle.isEmpty else { return }
        if let existing {
            existing.title = trimmedTitle
            existing.ingredientsText = ingredients
            existing.note = note
            existing.updatedAt = .now
        } else {
            modelContext.insert(PlannedMeal(dayKey: dayKey, slot: slot, title: trimmedTitle, ingredientsText: ingredients, note: note))
        }
        try? modelContext.save()
    }

    private func addIngredientsToList() {
        Task { @MainActor in
            if shopping.access == .notDetermined { _ = await shopping.requestAccess() }
            guard shopping.access == .granted else {
                shoppingResult = "Reminders access is off. Turn it on in Settings."
                return
            }
            guard let list = shopping.resolveList(id: listID, title: listTitle) else {
                shoppingResult = "Pick a shopping list first (Shopping, top right)."
                return
            }
            let current = await shopping.items(listID: list.id)
            let missing = IngredientParser.missing(IngredientParser.lines(ingredients), from: current)
            let total = IngredientParser.lines(ingredients).count
            do {
                let added = missing.isEmpty ? 0 : try shopping.addAll(missing, listID: list.id)
                let skipped = total - added
                shoppingResult = "Added \(added) to \(list.title)" + (skipped > 0 ? " · \(skipped) already there" : "") + "."
                if let shoppingResult { AccessibilityNotification.Announcement(shoppingResult).post() }
            } catch {
                shoppingResult = error.localizedDescription
            }
        }
    }
}
