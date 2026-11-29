import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var testScheduled = false

    var body: some View {
        NavigationStack {
            Form {
                placesSection
                planSection
                estimatesSection

                if !store.data.skippedDays.isEmpty || !store.data.skippedClasses.isEmpty {
                    Section {
                        ForEach(store.data.skippedDays.sorted(), id: \.self) { key in
                            Text("No commute · " + (Fmt.date(fromDayKey: key).map { Fmt.day($0) } ?? key))
                        }
                        ForEach(store.data.skippedClasses.sorted(), id: \.self) { key in
                            Text(skippedClassLabel(key))
                        }
                        Button("Clear skipped days and classes") { store.clearSkippedDays() }
                    } header: {
                        Text("Skipped")
                    }
                }

                Section {
                    Toggle("Sample mode", isOn: Binding(get: { store.isSampleMode },
                                                        set: { store.setSampleMode($0) }))
                    if store.isSampleMode {
                        Button("Reset sample data") { store.resetSampleData() }
                    }
                } header: {
                    Text("Demo")
                } footer: {
                    Text("Sample mode shows a timetable and a few weeks of made-up commutes so you can try the app right away. Your real records are kept separately and are not changed.")
                }

                Section {
                    Button("Allow notifications") {
                        Task {
                            _ = await Notifier.requestAuthorization()
                            store.rescheduleNotifications()
                        }
                    }
                    Button(testScheduled ? "Test sent — wait about 1 minute" : "Send a test notification in 1 minute") {
                        Notifier.scheduleTest()
                        testScheduled = true
                    }
                } header: {
                    Text("Notifications")
                } footer: {
                    Text("Reminders to start getting ready, finish, and leave are scheduled on this iPhone for the next week of school days.")
                }

                Section("How the plan is calculated") {
                    Text("Seated = first class − your buffer\nLeave = seated − door-to-seat time\nReady = leave − ready-to-door time\nStart getting ready = ready − getting-ready time")
                        .font(.callout)
                    Text("Door-to-seat time comes from your own commutes from the same place: first to this room at a similar class time, then to this room, then to the same building. Each needs 3 records; until then your own estimate is used. Usual uses the median of your last 7 records, Safe the 80th percentile.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Privacy") {
                    Text("Records and timetable screenshots stay on this iPhone. DoorToSeat does not use your location, an account, or a server.")
                        .font(.footnote)
                }
            }
            .navigationTitle("Settings")
        }
    }

    private func skippedClassLabel(_ key: String) -> String {
        let parts = key.split(separator: "|").map(String.init)
        guard parts.count == 2 else { return key }
        let day = Fmt.date(fromDayKey: parts[0]).map { Fmt.day($0) } ?? parts[0]
        let title = store.courseTitle(UUID(uuidString: parts[1])) ?? "Class"
        return "Not attending · \(title) · \(day)"
    }

    private var placesSection: some View {
        Section {
            ForEach(store.data.origins) { origin in
                HStack {
                    TextField("Place name", text: Binding(
                        get: { origin.name },
                        set: { store.renameOrigin(origin.id, to: $0) }))
                    if origin.id == store.currentOriginID {
                        Image(systemName: "checkmark").foregroundStyle(.tint)
                    }
                }
            }
            .onDelete { offsets in
                let list = store.data.origins
                store.deleteOrigins(Set(offsets.map { list[$0].id }))
            }
            Button("Add a place") { store.addOrigin(named: "New place") }
        } header: {
            Text("Places you leave from")
        } footer: {
            Text("Dorm, studio, family home… Door-to-seat records are kept per place. Choose today's place on the Today tab.")
        }
    }

    private var planSection: some View {
        Section {
            Picker("Plan for", selection: Binding(
                get: { store.data.settings.mode },
                set: { mode in store.updateSettings { $0.mode = mode } })) {
                ForEach(PlanMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Stepper("Seated \(store.data.settings.seatBufferMinutes) min before class",
                    value: Binding(get: { store.data.settings.seatBufferMinutes },
                                   set: { v in store.updateSettings { $0.seatBufferMinutes = v } }),
                    in: 0...30)
        } header: {
            Text("Plan")
        } footer: {
            Text(store.data.settings.mode.detail)
        }
    }

    private var estimatesSection: some View {
        Section {
            Stepper("Getting ready: \(store.data.settings.initialPrepMinutes) min",
                    value: Binding(get: { store.data.settings.initialPrepMinutes },
                                   set: { v in store.updateSettings { $0.initialPrepMinutes = v } }),
                    in: 0...180)
            Stepper("Ready → out the door: \(store.data.settings.initialDoorMinutes) min",
                    value: Binding(get: { store.data.settings.initialDoorMinutes },
                                   set: { v in store.updateSettings { $0.initialDoorMinutes = v } }),
                    in: 0...30)
            Stepper("Door to seat: \(store.data.settings.initialTravelMinutes) min",
                    value: Binding(get: { store.data.settings.initialTravelMinutes },
                                   set: { v in store.updateSettings { $0.initialTravelMinutes = v } }),
                    in: 1...240)
        } header: {
            Text("Your first estimates")
        } footer: {
            Text("Used until there are 3 real records.")
        }
    }
}
