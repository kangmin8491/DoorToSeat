import PhotosUI
import SwiftUI
import UIKit

/// Pick a timetable screenshot, read it on the device, then confirm or fix each class.
struct TimetableImportView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var pickerItem: PhotosPickerItem?
    @State private var items: [ImportedClass] = []
    @State private var working = false
    @State private var problem: String?
    @State private var replaceExisting = true
    @State private var recognized: [String] = []
    @State private var summary: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label(items.isEmpty ? "Choose a timetable screenshot" : "Choose a different screenshot",
                              systemImage: "photo.on.rectangle")
                    }
                    if working {
                        HStack {
                            ProgressView()
                            Text("Reading your timetable…").foregroundStyle(.secondary)
                        }
                    }
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    }
                } footer: {
                    Text("Use a screenshot of the weekly grid with the weekday names on top and the hours on the left. The image is read on this iPhone and is not uploaded.")
                }

                if !recognized.isEmpty {
                    Section {
                        if let summary {
                            Text(summary).font(.caption)
                        }
                        DisclosureGroup("Recognized text (\(recognized.count))") {
                            Text(recognized.joined(separator: " | "))
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    } footer: {
                        Text("Everything the iPhone could read in the screenshot, top to bottom.")
                    }
                }

                if !items.isEmpty {
                    Section {
                        ForEach($items) { $item in
                            ImportedClassRow(item: $item)
                        }
                    } header: {
                        Text("Found \(items.count) classes — check each one")
                    } footer: {
                        Text("Start times are read from the grid and rounded to 15 minutes. Turn off anything that isn't a class.")
                    }

                    Section {
                        Toggle("Replace my current timetable", isOn: $replaceExisting)
                    }
                }
            }
            .navigationTitle("Import timetable")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!items.contains { $0.include && !$0.title.isEmpty })
                }
            }
            .onChange(of: pickerItem) { _, newItem in
                guard let newItem else { return }
                Task { await read(newItem) }
            }
        }
    }

    private func read(_ item: PhotosPickerItem) async {
        working = true
        problem = nil
        recognized = []
        summary = nil
        defer { working = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data)?.cgImage else {
                problem = "Couldn't open that image."
                return
            }
            let tokens = try await Task.detached(priority: .userInitiated) {
                try TimetableParser.recognize(image)
            }.value
            recognized = tokens.map(\.text)
            guard !tokens.isEmpty else { throw TimetableParser.ParseError.noText }
            let report = try TimetableParser.parse(tokens)
            let found = report.classes
            items = found
            summary = "Weekdays: " + report.weekdays.map { Fmt.shortWeekday($0) }.joined(separator: " ")
                + " · Hour labels: " + report.hours.map { String($0 > 12 ? $0 - 12 : $0) }.joined(separator: " ")
            if found.isEmpty {
                problem = "No classes were found. You can add classes by hand on the Timetable tab."
            }
        } catch {
            items = []
            problem = error.localizedDescription
        }
    }

    private func save() {
        let courses = items.filter { $0.include && !$0.title.isEmpty }.map { item in
            let room = item.roomText.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = TimetableParser.splitRoom(room.isEmpty ? item.title : room)
            let roomID = store.roomID(name: parts.name, building: parts.building)
            return Course(title: item.title, roomID: roomID, weekday: item.weekday, startMinute: item.startMinute)
        }
        if replaceExisting {
            store.replaceTimetable(with: courses)
        } else {
            store.saveCourses(courses)
        }
        Task {
            _ = await Notifier.requestAuthorization()
            store.rescheduleNotifications()
        }
        dismiss()
    }
}

private struct ImportedClassRow: View {
    @Binding var item: ImportedClass

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle("Include", isOn: $item.include).labelsHidden()
                TextField("Class name", text: $item.title)
                    .font(.headline)
            }
            HStack {
                Picker("Day", selection: $item.weekday) {
                    ForEach(Fmt.weekdayOrder, id: \.self) { weekday in
                        Text(Fmt.shortWeekday(weekday)).tag(weekday)
                    }
                }
                .labelsHidden()
                DatePicker("Starts", selection: Binding(
                    get: { Fmt.date(forMinute: item.startMinute) },
                    set: { item.startMinute = Fmt.minute(of: $0) }),
                           displayedComponents: .hourAndMinute)
                    .labelsHidden()
                Spacer()
            }
            TextField("Room (e.g. 204)", text: $item.roomText)
                .font(.subheadline)
        }
        .opacity(item.include ? 1 : 0.45)
    }
}
