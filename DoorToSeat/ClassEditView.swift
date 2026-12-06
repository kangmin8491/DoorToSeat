import SwiftUI

/// Add or edit a weekly class. A new class can repeat on several weekdays at once.
struct ClassEditView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let course: Course?

    @State private var loaded = false
    @State private var title = ""
    @State private var weekdays: Set<Int> = []
    @State private var start = Fmt.date(forMinute: 9 * 60)
    @State private var roomChoice: UUID?
    @State private var newBuilding = ""
    @State private var newRoom = ""
    @State private var confirmDelete = false
    @State private var isCommute = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Class name", text: $title)
                    DatePicker("Starts at", selection: $start, displayedComponents: .hourAndMinute)
                    Toggle("I commute to this class", isOn: $isCommute)
                } header: {
                    Text("Class")
                } footer: {
                    Text("Turn off for classes you don't go to from home (e.g. on-site volunteering). They stay in your timetable but get no plan or reminders.")
                }

                Section {
                    ForEach(Fmt.weekdayOrder, id: \.self) { weekday in
                        Toggle(Fmt.weekdayName(weekday), isOn: Binding(
                            get: { weekdays.contains(weekday) },
                            set: { on in
                                if on { weekdays.insert(weekday) } else { weekdays.remove(weekday) }
                            }))
                    }
                } header: {
                    Text("Days")
                } footer: {
                    if course != nil {
                        Text("Turning on more days adds a copy of this class on those days.")
                    }
                }

                Section {
                    Picker("Room", selection: $roomChoice) {
                        ForEach(store.data.rooms) { room in
                            Text(room.displayName).tag(Optional(room.id))
                        }
                        Text("New room…").tag(UUID?.none)
                    }
                    if roomChoice == nil {
                        TextField("Building (e.g. Science Hall)", text: $newBuilding)
                        TextField("Room (e.g. 204)", text: $newRoom)
                    }
                } header: {
                    Text("Where you sit")
                } footer: {
                    Text("Travel records are kept per room, so pick the same room again for the same classroom.")
                }

                if course != nil {
                    Section {
                        Button("Delete class", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(course == nil ? "Add class" : "Edit class")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!canSave)
                }
            }
            .confirmationDialog("Delete this class?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let course { store.deleteCourses([course.id]) }
                    dismiss()
                }
            }
            .onAppear(perform: loadOnce)
        }
    }

    private var canSave: Bool {
        !trimmed(title).isEmpty && !weekdays.isEmpty && (roomChoice != nil || !trimmed(newRoom).isEmpty)
    }

    private func loadOnce() {
        guard !loaded else { return }
        loaded = true
        if let course {
            title = course.title
            weekdays = [course.weekday]
            start = Fmt.date(forMinute: course.startMinute)
            roomChoice = course.roomID
            isCommute = course.plansCommute
        } else {
            roomChoice = store.data.rooms.first?.id
        }
    }

    private func save() {
        let roomID = roomChoice ?? store.roomID(name: trimmed(newRoom), building: trimmed(newBuilding))
        let minute = Fmt.minute(of: start)
        var days = Fmt.weekdayOrder.filter { weekdays.contains($0) }
        var result: [Course] = []
        if let course, let keep = days.contains(course.weekday) ? course.weekday : days.first {
            var updated = course
            updated.title = trimmed(title)
            updated.weekday = keep
            updated.startMinute = minute
            updated.roomID = roomID
            updated.isCommute = isCommute
            result.append(updated)
            days.removeAll { $0 == keep }
        }
        for day in days {
            result.append(Course(title: trimmed(title), roomID: roomID, weekday: day, startMinute: minute,
                                 isCommute: isCommute))
        }
        store.saveCourses(result)
        Task {
            _ = await Notifier.requestAuthorization()
            store.rescheduleNotifications()
        }
        dismiss()
    }

    private func trimmed(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
