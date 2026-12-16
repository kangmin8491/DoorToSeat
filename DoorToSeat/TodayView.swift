import SwiftUI

struct TodayView: View {
    @Environment(AppStore.self) private var store
    @State private var message: String?
    @State private var showingImport = false
    @State private var showingAddClass = false
    @State private var showingPractice = false
    @State private var picking: LocationTarget?
    @State private var showManual = false
    @State private var roomChange: Commute?
    private let auth = LocationAuth.shared

    var body: some View {
        NavigationStack {
            Group {
                if let trip = store.activePractice {
                    List {
                        tripSection(trip)
                    }
                } else if store.data.courses.isEmpty && store.activeSession == nil {
                    ContentUnavailableView {
                        Label("Add your timetable", systemImage: "calendar.badge.plus")
                    } description: {
                        Text("Import a screenshot of your timetable or add classes by hand. DoorToSeat plans each school day around your first class.")
                    } actions: {
                        Button("Import screenshot") { showingImport = true }
                            .buttonStyle(.borderedProminent)
                        Button("Add a class") { showingAddClass = true }
                    }
                } else if let commute = store.nextCommute {
                    let plan = store.plan(for: commute)
                    SwiftUI.TimelineView(.periodic(from: .now, by: 30)) { context in
                        List {
                            expirySection(now: context.date)
                            headline(commute: commute, plan: plan, now: context.date)
                            alarmRow(plan: plan)
                            setupSection(commute: commute)
                            statusSection(plan: plan)
                            startSection
                            timeline(commute: commute, plan: plan)
                            Section {
                                DisclosureGroup("Mark moments by hand", isExpanded: $showManual) {
                                    recordRows
                                }
                            } footer: {
                                Text("Getting ready, or fixing a trip that wasn't detected.")
                            }
                            if store.activeSession == nil {
                                Section {
                                    Button("Not going to \(commute.title) on \(Fmt.day(commute.classStart))") {
                                        store.skipClass(commute)
                                    }
                                    Button("No commute on \(Fmt.day(commute.classStart))") {
                                        store.skip(dayKey: commute.dayKey)
                                    }
                                    if commute.courseID != nil {
                                        Button("Exam or change on \(Fmt.day(commute.classStart))…") {
                                            roomChange = commute
                                        }
                                    }
                                } footer: {
                                    Text("Skipping a class makes your next class that day the one you commute for. A change (exam room or time) counts for that day only.")
                                }
                                .font(.footnote)
                            }
                        }
                    }
                } else {
                    ContentUnavailableView("No classes in the next week", systemImage: "moon.zzz",
                                           description: Text("Check your timetable, or clear skipped days in Settings."))
                }
            }
            .navigationTitle("Today")
            .sheet(isPresented: $showingImport) { TimetableImportView() }
            .sheet(isPresented: $showingAddClass) { ClassEditView(course: nil) }
            .sheet(isPresented: $showingPractice) { PracticeRunView() }
            .sheet(item: $roomChange) { commute in
                RoomChangeView(commute: commute) { roomID in
                    // A building with no location yet: ask where it is, so arrival can be detected.
                    if let group = store.buildingGroup(ofRoom: roomID), group.coordinate == nil {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { picking = .building(group.id) }
                    }
                }
            }
            .locationPicker($picking, store: store)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingPractice = true
                    } label: {
                        Label("Measure a route", systemImage: "stopwatch")
                    }
                    .disabled(store.activeSession != nil && store.activePractice == nil)
                }
            }
            .alert("Not saved", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
        }
    }

    // MARK: Headline

    /// A free-account test build stops opening after about a week; warn before tracking dies.
    @ViewBuilder
    private func expirySection(now: Date) -> some View {
        if AppExpiry.isSoon(now: now), let date = AppExpiry.date {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(date > now ? "This build stops \(Fmt.clock(date, sameDayAs: now))" : "This build has expired")
                            .font(.headline)
                        Text("Reinstall DoorToSeat from Xcode before then, or automatic tracking stops. Your records stay.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
        }
    }

    /// Shows the wake-up alarm when one is set for this commute.
    @ViewBuilder
    private func alarmRow(plan: DayPlan) -> some View {
        if store.data.settings.wakeAlarm, store.activeSession == nil, let next = WakeAlarm.shared.nextAlarm,
           abs(next.timeIntervalSince(plan.prepStart)) < 60 {
            Section {
                Label("Alarm set for \(Fmt.clock(next))", systemImage: "alarm.fill")
                    .foregroundStyle(.orange)
            }
        }
    }

    private func headline(commute: Commute, plan: DayPlan, now: Date) -> some View {
        let (title, subtitle) = headlineText(commute: commute, plan: plan, now: now)
        return Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.title2.bold())
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private func headlineText(commute: Commute, plan: DayPlan, now: Date) -> (String, String) {
        let room = store.roomName(commute.roomID)
        let classLine = "\(commute.title) at \(Fmt.clock(plan.classStart, sameDayAs: now)) · \(room)"
        if let active = store.activeSession, !active.isEmpty {
            switch store.nextStep {
            case .prepStart: return ("Start getting ready", classLine)
            case .ready: return ("Be ready by \(Fmt.clock(plan.ready))", classLine)
            case .leftHome: return ("Leave by \(Fmt.clock(plan.leave))", classLine)
            default: return ("Be at the building by \(Fmt.clock(plan.arriveBy))", "On your way · \(room)")
            }
        }
        if now < plan.prepStart {
            return ("Start getting ready at \(Fmt.clock(plan.prepStart, sameDayAs: now))", classLine)
        } else if now < plan.ready {
            return ("Getting ready — be done by \(Fmt.clock(plan.ready))", classLine)
        } else if now < plan.leave {
            return ("Leave by \(Fmt.clock(plan.leave))", classLine)
        } else {
            return ("You should be on your way", "At the building by \(Fmt.clock(plan.arriveBy)) · \(room)")
        }
    }

    // MARK: Setup for automatic tracking

    /// Shows only what is still missing for automatic tracking.
    @ViewBuilder
    private func setupSection(commute: Commute) -> some View {
        let originID = store.currentOriginID
        let origin = store.data.origins.first { $0.id == originID }
        let group = store.buildingGroup(ofRoom: commute.roomID)
        let needsOrigin = origin.map { !$0.hasLocation } ?? false
        let needsBuilding = group.map { $0.coordinate == nil } ?? false
        if store.data.settings.autoTracking && !store.isSampleMode && (needsOrigin || needsBuilding || !auth.isAlways) {
            Section {
                if needsOrigin, let origin {
                    Button("Set where \(origin.name) is", systemImage: "house") { picking = .origin(origin.id) }
                }
                if needsBuilding, let group {
                    Button("Set where \(group.name) is", systemImage: "building.2") { picking = .building(group.id) }
                }
                if !auth.isAlways {
                    Button("Allow location — Always", systemImage: "location") { auth.request() }
                }
            } header: {
                Text("Turn on automatic tracking")
            } footer: {
                Text("Then you don't need to tap anything: leaving home and reaching the building are recorded by themselves.")
            }
        }
    }

    // MARK: Status

    /// One clear status and one button for the current moment.
    private func statusSection(plan: DayPlan) -> some View {
        let active = store.activeSession
        let auto = store.data.settings.autoTracking && auth.isAlways && !store.isSampleMode
        return Section {
            if let active, let entrance = active.entrance, active.seated == nil {
                status(icon: "building.2.fill", tint: .green,
                       title: "At the building \(Fmt.clock(entrance))",
                       detail: "\(store.roomName(active.roomID)). Trip recorded. Tap Seated only if you also want the seat time.")
                bigButton("I'm seated (optional)", icon: "chair", tint: .green) { message = store.record(.seated) }
            } else if let active, let left = active.leftHome {
                let advice = plan.advice(leavingAt: left)
                status(icon: advice.symbol, tint: adviceTint(advice),
                       title: "On your way · left \(Fmt.clock(left))\(active.autoDetected ? " (auto)" : "")",
                       detail: advice.message + (auto ? " Arrival is recorded at the building." : " Tap when you get there."))
                bigButton(auto ? "I'm here (by hand)" : "I'm here", icon: "building.2", tint: .green) { message = store.record(.seated) }
            } else if Date() > plan.leave {
                let advice = plan.advice(leavingAt: .now)
                status(icon: advice.symbol, tint: adviceTint(advice),
                       title: "Leave now — \(Int(Date().timeIntervalSince(plan.leave) / 60) + 1) min past your leave time",
                       detail: advice.message)
                bigButton(auto ? "Leaving now (by hand)" : "Leave home now", icon: "door.left.hand.open",
                          tint: auto ? .gray : .accentColor) { message = store.record(.leftHome) }
            } else {
                status(icon: auto ? "location.fill" : "hand.tap", tint: auto ? .blue : .orange,
                       title: auto ? "Automatic tracking is on" : "Tap when you leave",
                       detail: auto ? "Just leave at \(Fmt.clock(plan.leave)). Leaving home is recorded by itself."
                                    : "Leave at \(Fmt.clock(plan.leave)), then tap when you reach the building.")
                bigButton(auto ? "Leaving now (by hand)" : "Leave home now", icon: "door.left.hand.open",
                          tint: auto ? .gray : .accentColor) { message = store.record(.leftHome) }
            }
        }
    }

    private func adviceTint(_ advice: EffortAdvice) -> Color {
        switch advice.level {
        case .relaxed, .normal: return .green
        case .brisk: return .orange
        case .hurry, .late: return .red
        }
    }

    private func status(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(tint).frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func bigButton(_ title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
    }

    /// A trip with no class (an evening walk, a practice run) in progress.
    private func tripSection(_ trip: CommuteSession) -> some View {
        Section {
            status(icon: "figure.walk", tint: .blue,
                   title: "Trip from \(store.originName(trip.originID))",
                   detail: trip.entrance.map { "Arrived \(Fmt.clock($0)) · \(store.roomName(trip.roomID))" }
                       ?? "Left \(trip.leftHome.map { Fmt.clock($0) } ?? "–"). Measuring until you reach a class building.")
            Picker("Going to", selection: Binding(
                get: { store.room(trip.roomID) == nil ? nil : Optional(trip.roomID) },
                set: { if let id = $0 { store.setActiveRoom(id) } })) {
                Text("Choose a room").tag(UUID?.none)
                ForEach(store.data.rooms) { room in
                    Text(room.displayName).tag(Optional(room.id))
                }
            }
            bigButton("I'm here", icon: "building.2", tint: .green) { message = store.record(.seated) }
            Button("Not a trip to class — discard", role: .destructive) { store.discardActive() }
        } footer: {
            Text("Trips without a class still teach DoorToSeat how long your route takes.")
        }
    }

    // MARK: Starting place and plan mode

    private var startSection: some View {
        Section {
            Picker("Leaving from", selection: Binding(
                get: { store.currentOriginID ?? store.data.origins.first?.id ?? UUID() },
                set: { store.setCurrentOrigin($0) })) {
                ForEach(store.data.origins) { origin in
                    Text(origin.name).tag(origin.id)
                }
            }
            .disabled(store.activeSession != nil)
            Picker("Plan for", selection: Binding(
                get: { store.data.settings.mode },
                set: { mode in store.updateSettings { $0.mode = mode } })) {
                ForEach(PlanMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        } footer: {
            Text(store.data.settings.mode.detail)
        }
    }

    // MARK: Timeline

    private func timeline(commute: Commute, plan: DayPlan) -> some View {
        let origin = store.originName(store.currentOriginID)
        return Section {
            row("Start getting ready", plan.prepStart, plan,
                detail: "Getting ready ~\(plan.prep.minutes) min · \(plan.prep.basis)")
            row("Ready", plan.ready, plan,
                detail: "Ready → out the door ~\(plan.door.minutes) min · \(plan.door.basis)")
            row("Leave \(origin)", plan.leave, plan,
                detail: "Door to building ~\(plan.travel.minutes) min · \(plan.travel.basis) · hurrying ~\(plan.fastestTravelMinutes) min",
                highlight: true)
            row("At the building", plan.arriveBy, plan,
                detail: plan.bufferMinutes == 0 ? "When class starts" : "\(plan.bufferMinutes) min before class")
            row(commute.title, plan.classStart, plan,
                detail: store.roomName(commute.roomID))
        } header: {
            Text("Plan for \(Fmt.day(plan.classStart))")
        }
    }

    private func row(_ title: String, _ date: Date, _ plan: DayPlan, detail: String,
                     highlight: Bool = false) -> some View {
        let passed = date < .now
        return HStack(alignment: .firstTextBaseline) {
            Text(Fmt.clock(date, sameDayAs: plan.classStart))
                .font(highlight ? .title3.bold().monospacedDigit() : .body.monospacedDigit())
                .frame(minWidth: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(highlight ? .headline : .body)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(passed ? Color.secondary : Color.primary)
        .opacity(passed ? 0.6 : 1)
    }

    // MARK: Recording

    @ViewBuilder
    private var recordRows: some View {
        let active = store.activeSession
        ForEach(Step.allCases) { step in
            let recorded = active?.time(step)
            let isNext = recorded == nil && step == store.nextStep
            Button {
                message = store.record(step)
            } label: {
                HStack {
                    Image(systemName: step.symbol)
                    Text(step == .entrance ? "Building entrance (optional)" : step.title)
                    Spacer()
                    if let recorded {
                        Text(Fmt.clock(recorded)).monospacedDigit()
                        Image(systemName: "checkmark")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.bordered)
            .tint(isNext ? Color.accentColor : Color.gray)
            .disabled(recorded != nil)
        }
        if let active, !active.isEmpty {
            HStack {
                Button("Undo last") { store.undoLast() }
                Spacer()
                Button("Discard", role: .destructive) { store.discardActive() }
            }
            .buttonStyle(.borderless)
        }
    }
}
