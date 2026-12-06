import SwiftUI

/// The weekly timetable. The first class of each day is the one DoorToSeat plans the commute for.
struct TimetableView: View {
    @Environment(AppStore.self) private var store
    @State private var editing: Course?
    @State private var adding = false
    @State private var importing = false

    var body: some View {
        NavigationStack {
            List {
                if store.data.courses.isEmpty {
                    Section {
                        Text("No classes yet. Import a screenshot of your timetable or add classes by hand.")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(Fmt.weekdayOrder, id: \.self) { weekday in
                    let list = store.data.courses
                        .filter { $0.weekday == weekday }
                        .sorted { $0.startMinute < $1.startMinute }
                    if !list.isEmpty {
                        Section(Fmt.weekdayName(weekday)) {
                            ForEach(list) { course in
                                Button {
                                    editing = course
                                } label: {
                                    row(course, isCommute: course.id == list.first(where: { $0.plansCommute })?.id)
                                }
                                .foregroundStyle(.primary)
                            }
                            .onDelete { offsets in
                                store.deleteCourses(Set(offsets.map { list[$0].id }))
                            }
                        }
                    }
                }
                if !store.data.courses.isEmpty {
                    Section {
                    } footer: {
                        Text("Marked classes are the first of each day — the ones you commute for.")
                    }
                }
            }
            .navigationTitle("Timetable")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        importing = true
                    } label: {
                        Label("Import screenshot", systemImage: "text.viewfinder")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        adding = true
                    } label: {
                        Label("Add class", systemImage: "plus")
                    }
                }
            }
            .sheet(item: $editing) { course in
                ClassEditView(course: course)
            }
            .sheet(isPresented: $adding) {
                ClassEditView(course: nil)
            }
            .sheet(isPresented: $importing) {
                TimetableImportView()
            }
        }
    }

    private func row(_ course: Course, isCommute: Bool) -> some View {
        HStack {
            Text(course.startText)
                .monospacedDigit()
                .frame(minWidth: 72, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(course.title)
                Text(store.roomName(course.roomID))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !course.plansCommute {
                Text("No commute").font(.caption2).foregroundStyle(.secondary)
            } else if isCommute {
                Image(systemName: "door.left.hand.open")
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Commute class")
            }
        }
    }
}
