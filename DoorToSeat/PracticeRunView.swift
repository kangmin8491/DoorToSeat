import SwiftUI

/// Measure door-to-seat time any time, not only before a class.
/// The record counts for that place → room, just like a real commute.
struct PracticeRunView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var originID: UUID?
    @State private var roomID: UUID?
    @State private var finished: CommuteSession?

    var body: some View {
        NavigationStack {
            Group {
                if let finished {
                    result(finished)
                } else if let run = store.activePractice {
                    running(run)
                } else {
                    setup
                }
            }
            .navigationTitle("Measure a route")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(finished == nil ? "Close" : "Done") { dismiss() }
                }
            }
            .onAppear {
                originID = originID ?? store.currentOriginID
                roomID = roomID ?? store.nextCommute?.roomID ?? store.data.rooms.first?.id
            }
        }
    }

    // MARK: Before starting

    private var setup: some View {
        Form {
            Section {
                Picker("From", selection: $originID) {
                    ForEach(store.data.origins) { origin in
                        Text(origin.name).tag(Optional(origin.id))
                    }
                }
                Picker("To", selection: $roomID) {
                    ForEach(store.data.rooms) { room in
                        Text(room.displayName).tag(Optional(room.id))
                    }
                }
            } footer: {
                Text("Walk the route as you would before class: start at your door, stop when you sit down in the room. Three runs are enough to replace your estimate.")
            }

            Section {
                Button {
                    if let originID, let roomID {
                        store.startPractice(from: originID, to: roomID)
                    }
                } label: {
                    Label("Leaving now — start", systemImage: "door.left.hand.open")
                        .font(.title3.bold())
                        .frame(maxWidth: .infinity, minHeight: 64)
                }
                .buttonStyle(.borderedProminent)
                .disabled(originID == nil || roomID == nil)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            }
        }
    }

    // MARK: While walking

    private func running(_ run: CommuteSession) -> some View {
        VStack(spacing: 24) {
            Spacer()
            Text("\(store.originName(run.originID)) → \(store.roomName(run.roomID))")
                .font(.headline)
                .multilineTextAlignment(.center)
            SwiftUI.TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(elapsed(from: run.leftHome ?? context.date, to: context.date))
                    .font(.system(size: 64, weight: .semibold, design: .rounded).monospacedDigit())
            }
            Button {
                _ = store.record(.entrance)
            } label: {
                Label(run.entrance.map { "Entrance \(Fmt.clock($0))" } ?? "Building entrance (optional)",
                      systemImage: "building.2")
            }
            .buttonStyle(.bordered)
            .disabled(run.entrance != nil)

            Button {
                let id = run.id
                _ = store.record(.seated)
                finished = store.data.sessions.first { $0.id == id }
            } label: {
                Label("Seated — stop", systemImage: "chair")
                    .font(.title2.bold())
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .padding(.horizontal)

            Button("Discard this run", role: .destructive) { store.discardActive() }
            Spacer()
        }
        .padding()
    }

    // MARK: After

    private func result(_ run: CommuteSession) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(.green)
            Text("Door to seat: \(Fmt.minutes(run.travelSeconds))")
                .font(.title.bold())
            if let inside = run.entranceToSeatSeconds {
                Text("Entrance to seat: \(Fmt.minutes(inside))").foregroundStyle(.secondary)
            }
            Text("\(store.originName(run.originID)) → \(store.roomName(run.roomID))")
                .foregroundStyle(.secondary)
            Text("Saved. It now counts toward your plan for this room.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding()
    }

    private func elapsed(from start: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
