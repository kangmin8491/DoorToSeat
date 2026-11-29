import SwiftUI

struct TodayView: View {
    @Environment(AppStore.self) private var store
    @State private var message: String?
    @State private var showingImport = false
    @State private var showingAddClass = false
    @State private var showingPractice = false

    var body: some View {
        NavigationStack {
            Group {
                if store.activePractice != nil {
                    ContentUnavailableView {
                        Label("Practice run in progress", systemImage: "figure.walk")
                    } description: {
                        Text("You're measuring a route. Tap Seated when you sit down.")
                    } actions: {
                        Button("Open practice run") { showingPractice = true }
                            .buttonStyle(.borderedProminent)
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
                            headline(commute: commute, plan: plan, now: context.date)
                            quickSection
                            startSection
                            timeline(commute: commute, plan: plan)
                            recordSection
                            if store.activeSession == nil {
                                Section {
                                    Button("Not going to \(commute.title) on \(Fmt.day(commute.classStart))") {
                                        store.skipClass(commute)
                                    }
                                    Button("No commute on \(Fmt.day(commute.classStart))") {
                                        store.skip(dayKey: commute.dayKey)
                                    }
                                } footer: {
                                    Text("Skipping a class makes your next class that day the one you commute for.")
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
            default: return ("Be seated by \(Fmt.clock(plan.seatTarget))", "On your way · \(room)")
            }
        }
        if now < plan.prepStart {
            return ("Start getting ready at \(Fmt.clock(plan.prepStart, sameDayAs: now))", classLine)
        } else if now < plan.ready {
            return ("Getting ready — be done by \(Fmt.clock(plan.ready))", classLine)
        } else if now < plan.leave {
            return ("Leave by \(Fmt.clock(plan.leave))", classLine)
        } else {
            return ("You should be on your way", "Seat target \(Fmt.clock(plan.seatTarget)) · \(room)")
        }
    }

    // MARK: Quick record

    /// The two taps that matter most, big enough to hit while walking.
    private var quickSection: some View {
        let active = store.activeSession
        return Section {
            HStack(spacing: 12) {
                quickButton(.leftHome, label: "Leave home", recorded: active?.leftHome)
                quickButton(.seated, label: "Seated", recorded: active?.seated)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        } footer: {
            Text("No class right now? Use the stopwatch button to measure your route any time — evening walks count too. Tip: say “I'm leaving with DoorToSeat” to Siri, or set Back Tap.")
        }
    }

    private func quickButton(_ step: Step, label: String, recorded: Date?) -> some View {
        Button {
            message = store.record(step)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: step.symbol).font(.title)
                Text(label).font(.headline)
                Text(recorded.map { Fmt.clock($0) } ?? "Tap now")
                    .font(.caption)
                    .opacity(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: 96)
        }
        .buttonStyle(.borderedProminent)
        .tint(step == .leftHome ? Color.accentColor : Color.green)
        .disabled(recorded != nil)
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
                detail: "Door to seat ~\(plan.travel.minutes) min · \(plan.travel.basis)",
                highlight: true)
            row("Seated", plan.seatTarget, plan,
                detail: "\(plan.bufferMinutes) min before class")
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

    private var recordSection: some View {
        let active = store.activeSession
        return Section {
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
                    .frame(maxWidth: .infinity, minHeight: step == .entrance ? 28 : 40)
                }
                .buttonStyle(.borderedProminent)
                .tint(isNext ? Color.accentColor : Color.gray.opacity(step == .entrance ? 0.35 : 0.55))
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
        } header: {
            Text("Record this commute")
        } footer: {
            Text("Tap each moment as it happens. You can skip getting ready and start from Leave home. Fix mistakes in Records.")
        }
    }
}
