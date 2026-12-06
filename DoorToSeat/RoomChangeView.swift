import SwiftUI

/// Changes one class meeting for that day only: an exam in another building, a moved lecture.
struct RoomChangeView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let commute: Commute
    /// Called with the chosen room after saving, so the caller can ask where a new building is.
    var onSave: (UUID?) -> Void = { _ in }

    @State private var roomChoice: UUID?
    @State private var newRoom = ""
    @State private var newBuilding = ""
    @State private var start = Date()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Starts at", selection: $start, displayedComponents: .hourAndMinute)
                    Picker("Room", selection: $roomChoice) {
                        ForEach(store.data.rooms) { room in
                            Text(room.displayName).tag(Optional(room.id))
                        }
                        Text("New room…").tag(UUID?.none)
                    }
                    if roomChoice == nil {
                        TextField("Building (e.g. Medical Bldg 4)", text: $newBuilding)
                        TextField("Room (optional)", text: $newRoom)
                    }
                } header: {
                    Text("\(commute.title) · \(Fmt.day(commute.classStart))")
                } footer: {
                    Text("For an exam or a moved class. Only this day changes; your timetable stays as it is.")
                }
                if store.isChanged(commute) {
                    Section {
                        Button("Back to the timetable") {
                            store.changeClass(for: commute, roomID: nil, startMinute: nil)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Change this day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(roomChoice == nil && trimmed(newBuilding).isEmpty && trimmed(newRoom).isEmpty)
                }
            }
            .onAppear {
                roomChoice = commute.roomID
                start = commute.classStart
            }
        }
    }

    private func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        let roomID = roomChoice ?? store.roomID(name: trimmed(newRoom), building: trimmed(newBuilding))
        let parts = Calendar.current.dateComponents([.hour, .minute], from: start)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        store.changeClass(for: commute, roomID: roomID, startMinute: minute)
        dismiss()
        onSave(roomID)
    }
}
