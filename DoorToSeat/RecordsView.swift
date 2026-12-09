import SwiftUI

struct RecordsView: View {
    @Environment(AppStore.self) private var store

    private var sessions: [CommuteSession] {
        store.data.sessions.sorted { $0.referenceDate > $1.referenceDate }
    }

    var body: some View {
        NavigationStack {
            Group {
                if sessions.isEmpty {
                    ContentUnavailableView("No records yet", systemImage: "figure.walk",
                                           description: Text("Record a commute on the Today tab."))
                } else {
                    List {
                        ForEach(sessions) { s in
                            NavigationLink {
                                RecordEditView(session: s)
                            } label: {
                                RecordRow(session: s,
                                          route: "\(store.originName(s.originID)) → \(store.roomName(s.roomID))",
                                          inProgress: s.id == store.data.activeSessionID)
                            }
                        }
                        .onDelete { offsets in
                            let list = sessions
                            store.deleteSessions(Set(offsets.map { list[$0].id }))
                        }
                    }
                }
            }
            .navigationTitle("Records")
            .toolbar {
                if !sessions.isEmpty {
                    ShareLink(item: store.csv(),
                              preview: SharePreview("DoorToSeat records (CSV)")) {
                        Label("Export CSV", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }
}

private struct RecordRow: View {
    let session: CommuteSession
    let route: String
    let inProgress: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(Fmt.day(session.referenceDate)).font(.headline)
                if session.mode == .vehicle {
                    Label("Bus/Car", systemImage: "bus")
                        .font(.caption2.bold())
                        .foregroundStyle(.purple)
                }
                if let effort = session.effort {
                    Text(effort.title)
                        .font(.caption2.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background((effort == .rushed ? Color.red : effort == .relaxed ? Color.green : Color.gray).opacity(0.15),
                                    in: Capsule())
                }
                if session.autoDetected {
                    Label("Auto", systemImage: "location.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.caption2)
                        .foregroundStyle(.blue)
                }
                if inProgress {
                    Text("In progress")
                        .font(.caption.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.blue.opacity(0.15), in: Capsule())
                }
            }
            Text(route).font(.subheadline).foregroundStyle(.secondary)
            Text("Getting ready \(Fmt.minutes(session.prepSeconds)) · Out the door \(Fmt.minutes(session.doorSeconds)) · Door to seat \(Fmt.minutes(session.travelSeconds))\(session.autoSeated ? " (seat time estimated)" : "")")
                .font(.caption)
                .foregroundStyle(.secondary)
            // The "no arrival" hint is done with once a seat time has been added.
            if !session.note.isEmpty, !(session.note == AppStore.noArrivalNote && session.seated != nil) {
                Text(session.note).font(.caption).italic()
            }
        }
    }
}

/// Fix a wrong tap or fill in a missed one.
struct RecordEditView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CommuteSession
    @State private var confirmDelete = false

    init(session: CommuteSession) {
        _draft = State(initialValue: session)
    }

    var body: some View {
        Form {
            Section("Route") {
                Picker("From", selection: $draft.originID) {
                    ForEach(store.data.origins) { origin in
                        Text(origin.name).tag(Optional(origin.id))
                    }
                }
                Picker("Room", selection: $draft.roomID) {
                    ForEach(store.data.rooms) { room in
                        Text(room.displayName).tag(room.id)
                    }
                }
                if let title = store.courseTitle(draft.courseID) {
                    LabeledContent("Class", value: title)
                }
            }

            Section {
                ForEach(Step.allCases) { step in
                    if draft.time(step) != nil {
                        HStack {
                            DatePicker(step.title, selection: binding(step),
                                       displayedComponents: [.date, .hourAndMinute])
                            Button {
                                draft.set(step, nil)
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    } else {
                        Button("Add \(step.title)") {
                            draft.set(step, suggestedTime(for: step))
                        }
                    }
                }
            } header: {
                Text("Times")
            } footer: {
                if let problem = draft.orderProblem {
                    Text(problem).foregroundStyle(.red)
                }
            }

            Section("Durations") {
                LabeledContent("Getting ready", value: Fmt.minutes(draft.prepSeconds))
                LabeledContent("Ready → out the door", value: Fmt.minutes(draft.doorSeconds))
                LabeledContent("Door to seat", value: Fmt.minutes(draft.travelSeconds))
                LabeledContent("Entrance → seat", value: Fmt.minutes(draft.entranceToSeatSeconds))
                if let planned = draft.plannedLeave {
                    LabeledContent("Recommended leave", value: Fmt.clock(planned))
                }
                if let late = draft.minutesLate(bufferMinutes: store.data.settings.seatBufferMinutes) {
                    LabeledContent("Seated vs target",
                                   value: late > 0.5 ? "\(Int(late.rounded())) min late" : "on time")
                }
            }

            Section {
                Picker("How you got there", selection: Binding(
                    get: { draft.mode },
                    set: { draft.mode = $0; draft.modeIsAuto = false; if $0 == .vehicle { draft.effort = nil } })) {
                    Text("Not set").tag(TravelMode?.none)
                    ForEach(TravelMode.allCases) { mode in
                        Text(mode.title).tag(Optional(mode))
                    }
                }
                Picker("How you walked", selection: Binding(
                    get: { draft.effort },
                    set: { draft.effort = $0; draft.effortIsAuto = false })) {
                    Text("Not set").tag(Effort?.none)
                    ForEach(Effort.allCases) { effort in
                        Text(effort.title).tag(Optional(effort))
                    }
                }
                if let steps = draft.steps, let meters = draft.walkedMeters {
                    LabeledContent("Walked", value: "\(steps) steps · \(String(format: "%.2f", meters / 1000)) km")
                }
                if let pace = draft.pace {
                    LabeledContent("Pace", value: "\(Int(pace)) m/min (usual \(Int(store.usualPace)))")
                }
            } header: {
                Text("Walking")
            } footer: {
                Text("Set automatically from your iPhone's motion data; change it if it's wrong. Bus or car trips are left out of walking plans. Rushed walks are counted as if walked at your usual pace.")
            }

            Section("Note") {
                TextField("e.g. Missed the bus", text: $draft.note, axis: .vertical)
            }

            Section {
                Button("Delete record", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(Fmt.day(draft.referenceDate))
        .toolbar {
            Button("Save") {
                store.updateSession(draft)
                dismiss()
            }
            .disabled(draft.orderProblem != nil)
        }
        .confirmationDialog("Delete this record?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.deleteSessions([draft.id])
                dismiss()
            }
        }
    }

    private func binding(_ step: Step) -> Binding<Date> {
        Binding(get: { draft.time(step) ?? .now },
                set: { draft.set(step, $0) })
    }

    /// The previous recorded time, so a filled-in mark starts in a sensible place.
    private func suggestedTime(for step: Step) -> Date {
        let earlier = Step.allCases.prefix { $0 != step }.compactMap { draft.time($0) }.last
        return earlier ?? draft.classStart ?? .now
    }
}
