import FamilyCore
import SwiftUI

// MARK: Add event

struct EventRequest: Identifiable {
    let id = UUID()
    let date: Date
}

/// Quick-add for an event, saved into the calendar the adult picks. A Google
/// calendar picked here is a Google calendar on the device, so the event goes
/// to Google Calendar through the phone's own account (§5, §6).
struct EventEditorSheet: View {
    let request: EventRequest
    let sources: [CalendarSource]
    let service: EventKitCalendarService
    /// Called with the new event's id and the calendar it went to, for Undo.
    let onSaved: (String, String, CalendarSource) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("familyCalendar.lastWriteID") private var lastWriteID = ""

    @State private var title = ""
    @State private var isAllDay = false
    @State private var start = Date()
    @State private var end = Date()
    @State private var location = ""
    @State private var calendarID = ""
    @State private var error: String?
    @State private var loaded = false

    private var writable: [CalendarSource] { sources.filter(\.allowsWrites) }

    private var accounts: [(String, [CalendarSource])] {
        let grouped = Dictionary(grouping: writable, by: \.accountLabel)
        return grouped.keys.sorted { lhs, rhs in
            // Google first: that's the family's main calendar home.
            let l = lhs.hasPrefix("Google"), r = rhs.hasPrefix("Google")
            return l != r ? l : lhs < rhs
        }.map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Event", text: $title)
                        .font(.title3)
                    TextField("Location (optional)", text: $location)
                }
                Section {
                    Toggle("All day", isOn: $isAllDay)
                    DatePicker("Starts", selection: $start, displayedComponents: isAllDay ? .date : [.date, .hourAndMinute])
                    DatePicker("Ends", selection: $end, in: start..., displayedComponents: isAllDay ? .date : [.date, .hourAndMinute])
                }
                Section("Calendar") {
                    if writable.isEmpty {
                        Text("No calendar on this device can take new events.")
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Calendar", selection: $calendarID) {
                            ForEach(accounts, id: \.0) { account, calendars in
                                Section(account) {
                                    ForEach(calendars) { cal in
                                        Text(cal.title).tag(cal.id)
                                    }
                                }
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(minHeight: 44)
                    }
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle("New event")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || calendarID.isEmpty)
                }
            }
            .onAppear(perform: setUp)
            .onChange(of: start) { _, new in
                // Never let the end fall before the start.
                if end < new { end = new.addingTimeInterval(isAllDay ? 0 : 3600) }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 440)
        #endif
    }

    private func setUp() {
        guard !loaded else { return }
        loaded = true
        let cal = Calendar.current
        // Next whole hour on the chosen day (or 9 AM if that day isn't today).
        let base = cal.isDateInToday(request.date) ? Date() : cal.date(bySettingHour: 8, minute: 0, second: 0, of: request.date) ?? request.date
        let hour = cal.dateInterval(of: .hour, for: base)?.end ?? base
        start = hour
        end = hour.addingTimeInterval(3600)
        let ids = Set(writable.map(\.id))
        if ids.contains(lastWriteID) {
            calendarID = lastWriteID
        } else if let google = writable.first(where: { $0.accountKind == .google }) {
            calendarID = google.id
        } else if let fallback = service.defaultWritableCalendarID, ids.contains(fallback) {
            calendarID = fallback
        } else {
            calendarID = writable.first?.id ?? ""
        }
    }

    private func save() {
        let cal = Calendar.current
        let draft = EventDraft(
            title: title,
            start: isAllDay ? cal.startOfDay(for: start) : start,
            end: isAllDay ? cal.startOfDay(for: end) : end,
            isAllDay: isAllDay,
            calendarID: calendarID,
            location: location
        )
        do {
            let id = try service.createEvent(draft)
            lastWriteID = calendarID
            if let source = sources.first(where: { $0.id == calendarID }) {
                onSaved(id, draft.title.trimmingCharacters(in: .whitespaces), source)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: Event detail

/// Read-only details for one event (editing stays in the Calendar or Google app
/// for now).
struct EventDetailSheet: View {
    let item: HubItem
    let source: CalendarSource?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if case .event(let event) = item.kind {
                    Section {
                        HStack(alignment: .top, spacing: 12) {
                            Capsule().fill(item.color).frame(width: 6, height: 44).accessibilityHidden(true)
                            Text(event.title).font(.title2.weight(.semibold))
                        }
                        Label(when(event), systemImage: "clock")
                        if let location = event.location {
                            Label(location, systemImage: "mappin.and.ellipse")
                        }
                        Label(source.map { "\($0.title) · \($0.accountLabel)" } ?? event.calendarTitle, systemImage: "calendar")
                        if let name = item.ownerName {
                            Label(name, systemImage: "person.fill")
                        }
                    }
                } else if case .chore(let occ) = item.kind {
                    Section {
                        Label(occ.label, systemImage: occ.sfSymbol).font(.title3)
                        Label("\(occ.ticketValue) ticket\(occ.ticketValue == 1 ? "" : "s")", systemImage: "star.fill")
                        if let name = item.ownerName {
                            Label(name, systemImage: "person.fill")
                        }
                    }
                }
            }
            .navigationTitle(item.ownerName.map { "\($0)'s" } ?? "Details")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 300)
        #endif
    }

    private func when(_ event: CalendarEventItem) -> String {
        let day = HubFormat.dayLong.string(from: event.start)
        if event.isAllDay { return "\(day), all day" }
        return "\(day), \(HubFormat.time.string(from: event.start)) – \(HubFormat.time.string(from: event.end))"
    }
}

// MARK: Calendars

/// Which calendars show, and whose each one is. Grouped by account so the
/// Google calendars sit together. Choices are kept on this device.
struct CalendarSourcesView: View {
    let sources: [CalendarSource]
    let children: [Child]
    @Binding var hiddenIDsCSV: String
    @Binding var ownersText: String
    @Binding var writeThroughEnabled: Bool

    @Environment(\.dismiss) private var dismiss
    @AppStorage("familyCalendar.googleGuideSeen") private var googleGuideSeen = false
    @State private var showGuide = false

    private var hidden: Set<String> { Set(hiddenIDsCSV.split(separator: ",").map(String.init)) }
    private var overrides: [String: CalendarOwner] { CalendarOwnership.decode(ownersText) }
    private var hasGoogle: Bool { sources.contains { $0.accountKind == .google } }

    private var accounts: [(String, [CalendarSource])] {
        let grouped = Dictionary(grouping: sources, by: \.accountLabel)
        return grouped.keys.sorted { lhs, rhs in
            let l = lhs.hasPrefix("Google"), r = rhs.hasPrefix("Google")
            return l != r ? l : lhs < rhs
        }.map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !hasGoogle {
                    Section {
                        Button {
                            showGuide = true
                        } label: {
                            Label("Add your Google calendars", systemImage: "plus.circle.fill")
                                .frame(minHeight: 44)
                        }
                    } footer: {
                        Text("No Google account on this device yet.")
                    }
                }

                ForEach(accounts, id: \.0) { account, calendars in
                    Section(account) {
                        ForEach(calendars) { source in
                            row(source)
                        }
                    }
                }

                Section {
                    Toggle("Put chores in each kid's calendar", isOn: $writeThroughEnabled)
                        .frame(minHeight: 44)
                } footer: {
                    Text("Needs a calendar named after the kid.")
                }
            }
            .navigationTitle("Calendars")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .automatic) {
                    Button {
                        showGuide = true
                    } label: {
                        Label("Google calendars help", systemImage: "info.circle")
                    }
                }
            }
            .sheet(isPresented: $showGuide) {
                GoogleCalendarGuide()
            }
            .onAppear {
                if !hasGoogle && !googleGuideSeen {
                    googleGuideSeen = true
                    showGuide = true
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
        #endif
    }

    private func row(_ source: CalendarSource) -> some View {
        let isShown = !hidden.contains(source.id)
        let owner = CalendarOwnership.owner(
            calendarID: source.id, calendarTitle: source.title, overrides: overrides,
            children: children.map { ($0.id, $0.name) }
        )
        return VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { isShown }, set: { setShown($0, id: source.id) })) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(source.color.map(Color.init(rgba:)) ?? .secondary)
                        .frame(width: 14, height: 14)
                        .accessibilityHidden(true)
                    Text(source.title)
                    if !source.allowsWrites {
                        Image(systemName: "lock.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("read only")
                    }
                }
            }
            .frame(minHeight: 44)
            if isShown {
                Picker("Whose", selection: Binding(get: { owner }, set: { setOwner($0, id: source.id) })) {
                    Text("Everyone").tag(CalendarOwner.family)
                    Text("Grown-ups").tag(CalendarOwner.grownUps)
                    ForEach(children) { child in
                        Text(child.name).tag(CalendarOwner.child(child.id))
                    }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
            }
        }
    }

    private func setShown(_ shown: Bool, id: String) {
        var ids = hidden
        if shown { ids.remove(id) } else { ids.insert(id) }
        hiddenIDsCSV = ids.sorted().joined(separator: ",")
    }

    private func setOwner(_ owner: CalendarOwner, id: String) {
        var map = overrides
        map[id] = owner
        ownersText = CalendarOwnership.encode(map)
    }
}

/// The one-time guide for bringing Google calendars in. Short steps only; the
/// app never signs in to Google itself — the device's own account does (§5).
struct GoogleCalendarGuide: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    #if os(macOS)
                    step(1, "System Settings ▸ Internet Accounts ▸ Add Account ▸ Google.")
                    step(2, "Sign in, then switch Calendars on (and Reminders, for shopping).")
                    #else
                    step(1, "Settings ▸ Apps ▸ Calendar ▸ Calendar Accounts ▸ Add Account ▸ Google.")
                    step(2, "Sign in, then switch Calendars on.")
                    #endif
                    step(3, "Shared Google calendars missing? Tick them at calendar.google.com/calendar/syncselect.")
                    step(4, "Back here, choose whose each calendar is so it shows in their colour.")
                }
            }
            .navigationTitle("Google calendars")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Got it") { dismiss() }
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #else
        .frame(minWidth: 420, minHeight: 300)
        #endif
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)")
                .font(.headline)
                .frame(minWidth: 28, minHeight: 28)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
                .accessibilityHidden(true)
            Text(text)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(n): \(text)")
    }
}
