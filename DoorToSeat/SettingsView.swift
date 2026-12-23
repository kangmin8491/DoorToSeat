import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var testScheduled = false
    @State private var alarmTestSet = false
    @State private var picking: LocationTarget?
    private let auth = LocationAuth.shared

    var body: some View {
        NavigationStack {
            Form {
                trackingSection
                alarmSection
                placesSection
                buildingsSection
                planSection
                estimatesSection

                Section {
                    DisclosureGroup("Tracking log (\(store.trackingLog.count))") {
                        if store.trackingLog.isEmpty {
                            Text("Nothing yet.").foregroundStyle(.secondary)
                        }
                        ForEach(Array(store.trackingLog.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption.monospaced())
                        }
                    }
                } footer: {
                    Text("What automatic tracking noticed: leaving and entering your places and buildings.")
                }

                if let expiry = AppExpiry.date {
                    Section {
                        LabeledContent("Test build works until", value: "\(Fmt.day(expiry)) \(Fmt.clock(expiry))")
                    } footer: {
                        Text("Installed from Xcode with a free account, the app stops opening after about a week. Reinstall before this date; records are kept.")
                    }
                }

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
                    Text("At the building = first class − your buffer\nLeave = at the building − door-to-building time\nReady = leave − ready-to-door time\nStart getting ready = ready − getting-ready time")
                        .font(.callout)
                    Text("Door-to-building time comes from your own commutes from the same place: first to this room at a similar class time, then to this room, then to the same building. Each needs 3 records; until then your own estimate is used. Usual uses the median of your last 7 records, Safe the 80th percentile.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Privacy") {
                    Text("Records, locations and timetable screenshots stay on this iPhone. DoorToSeat uses no account and no server.")
                        .font(.footnote)
                }
            }
            .navigationTitle("Settings")
            .locationPicker($picking, store: store)
        }
    }

    private var alarmSection: some View {
        Section {
            Toggle("Wake-up alarm", isOn: Binding(
                get: { store.data.settings.wakeAlarm },
                set: { on in
                    if on {
                        Task {
                            if await WakeAlarm.shared.requestAuthorization() {
                                store.updateSettings { $0.wakeAlarm = true }
                            } else {
                                auth.openSettings()
                            }
                        }
                    } else {
                        store.updateSettings { $0.wakeAlarm = false }
                    }
                }))
            if store.data.settings.wakeAlarm {
                LabeledContent("Next alarm", value: WakeAlarm.shared.nextAlarm.map { "\(Fmt.day($0)) \(Fmt.clock($0))" } ?? "None scheduled")
                Button(alarmTestSet ? "Test alarm set — rings in about 1 minute" : "Test alarm in 1 minute") {
                    Task {
                        alarmTestSet = await WakeAlarm.shared.scheduleTest()
                        // The test rings in a minute; after that it can be tried again.
                        try? await Task.sleep(for: .seconds(65))
                        alarmTestSet = false
                    }
                }
                .disabled(alarmTestSet)
            }
        } header: {
            Text("Alarm")
        } footer: {
            Text("Rings like the Clock app, even in silent mode, when it's time to start getting ready. The time follows your plan, so it moves as your records change.")
        }
    }

    private var trackingSection: some View {
        Section {
            Toggle("Record automatically", isOn: Binding(
                get: { store.data.settings.autoTracking },
                set: { on in
                    store.updateSettings { $0.autoTracking = on }
                    LocationMonitor.shared.refresh()
                }))
            LabeledContent("Location", value: auth.isAlways ? "Always" : "Not Always")
            if !auth.isAlways {
                Button("Allow location — Always") { auth.request() }
                Button("Open iPhone Settings") { auth.openSettings() }
            }
            LabeledContent("Walking data", value: Walking.isAuthorized ? "On" : (Walking.isDenied ? "Off" : "Not asked yet"))
            if !Walking.isAuthorized {
                Button("Allow Motion & Fitness") {
                    if Walking.isDenied {
                        auth.openSettings()
                    } else {
                        Task {
                            _ = await Walking.query(from: Date().addingTimeInterval(-3600), to: .now)
                            store.fillWalkingData()
                        }
                    }
                }
            }
        } header: {
            Text("Automatic tracking")
        } footer: {
            Text("\(auth.statusText). DoorToSeat notices when you leave a place below and when you reach a class building, and records the trip by itself — evening walks count too. The trip ends when you reach the building: that is the last point GPS can tell reliably, so plans count back from it. Tap Seated in class if you also want the seat time. Steps from your iPhone show whether you walked at your usual pace or rushed. Locations stay on this iPhone.")
        }
    }

    private var buildingsSection: some View {
        Section {
            ForEach(store.buildingGroups) { group in
                Button {
                    picking = .building(group.id)
                } label: {
                    HStack {
                        Text(group.name).foregroundStyle(.primary)
                        Spacer()
                        Text(group.coordinate == nil ? "Set on map" : "Location set")
                            .foregroundStyle(group.coordinate == nil ? Color.accentColor : Color.secondary)
                    }
                }
            }
        } header: {
            Text("Class buildings")
        } footer: {
            Text("Tap a building to set where it is. Rooms in the same building share one location.")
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
                    Button(origin.hasLocation ? "Location set" : "Set on map") {
                        picking = .origin(origin.id)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(origin.hasLocation ? Color.secondary : Color.accentColor)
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
            Text("Dorm, studio, family home… Set each one on the map so leaving it is recorded automatically. Trip records are kept per place.")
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
            Stepper(store.data.settings.seatBufferMinutes == 0
                        ? "At the building when class starts"
                        : "At the building \(store.data.settings.seatBufferMinutes) min before class",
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
            Stepper("Door to building: \(store.data.settings.initialTravelMinutes) min",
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
