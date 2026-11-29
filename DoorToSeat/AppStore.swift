import Foundation
import Observation

/// Holds the app's data, saves it on this iPhone, and keeps notifications in sync.
/// Real records and sample (demo) records live in separate files and never mix.
@Observable
final class AppStore {
    /// One store for the app and for Siri / Back Tap shortcuts.
    static let shared = AppStore()

    private(set) var real: AppData
    private(set) var sample: AppData
    private(set) var isSampleMode: Bool

    init() {
        isSampleMode = UserDefaults.standard.bool(forKey: "sampleMode")
        var loadedReal = AppStore.load("real.json") ?? AppData()
        AppStore.migrate(&loadedReal)
        real = loadedReal
        var loadedSample = AppStore.load("sample.json") ?? SampleData.make()
        if loadedSample.version < AppData.currentVersion || loadedSample.courses.isEmpty {
            loadedSample = SampleData.make()
        }
        sample = loadedSample
        save()
        rescheduleNotifications()
    }

    /// For Xcode previews: starts in sample mode without touching the saved setting.
    convenience init(previewSample: Bool) {
        self.init()
        if previewSample {
            isSampleMode = true
        }
    }

    /// The data set currently shown: sample data in sample mode, otherwise real data.
    var data: AppData {
        get { isSampleMode ? sample : real }
        set {
            if isSampleMode { sample = newValue } else { real = newValue }
            save()
        }
    }

    /// Applies a change, saves it, and refreshes notifications.
    private func update(_ change: (inout AppData) -> Void) {
        var d = data
        change(&d)
        data = d
        rescheduleNotifications()
    }

    // MARK: Migration

    /// Upgrades version 1 data (one dated class) to version 2 (weekly timetable + places).
    static func migrate(_ d: inout AppData) {
        if d.origins.isEmpty {
            d.origins = [Origin(name: "Home")]
        }
        if d.currentOriginID == nil || !d.origins.contains(where: { $0.id == d.currentOriginID }) {
            d.currentOriginID = d.origins.first?.id
        }
        if let legacy = d.nextClass {
            if d.courses.isEmpty {
                d.courses.append(Course(title: legacy.title, roomID: legacy.roomID,
                                        weekday: Calendar.current.component(.weekday, from: legacy.start),
                                        startMinute: Fmt.minute(of: legacy.start)))
            }
            d.settings.seatBufferMinutes = legacy.seatBufferMinutes
            d.settings.initialPrepMinutes = legacy.initialPrepMinutes
            d.settings.initialDoorMinutes = legacy.initialDoorMinutes
            d.settings.initialTravelMinutes = legacy.initialTravelMinutes
            d.nextClass = nil
        }
        let defaultOrigin = d.origins.first?.id
        for i in d.sessions.indices where d.sessions[i].originID == nil {
            d.sessions[i].originID = defaultOrigin
        }
        d.version = AppData.currentVersion
    }

    // MARK: Lookups

    func room(_ id: UUID?) -> Room? {
        guard let id else { return nil }
        return data.rooms.first { $0.id == id }
    }

    func roomName(_ id: UUID?) -> String {
        room(id)?.displayName ?? "Unknown room"
    }

    func originName(_ id: UUID?) -> String {
        guard let id else { return "Unknown place" }
        return data.origins.first { $0.id == id }?.name ?? "Deleted place"
    }

    func courseTitle(_ id: UUID?) -> String? {
        guard let id else { return nil }
        return data.courses.first { $0.id == id }?.title
    }

    /// The place the next commute starts from.
    var currentOriginID: UUID? {
        activeSession?.originID ?? data.currentOriginID ?? data.origins.first?.id
    }

    var activeSession: CommuteSession? {
        guard let id = data.activeSessionID else { return nil }
        return data.sessions.first { $0.id == id }
    }

    /// The first class of each upcoming school day, skipping days off and
    /// days whose commute is already recorded.
    func upcomingCommutes(from now: Date = .now, days: Int = 8) -> [Commute] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var result: [Commute] = []
        for offset in 0..<days {
            guard let day = cal.date(byAdding: .day, value: offset, to: today) else { continue }
            if data.skippedDays.contains(Fmt.dayKey(day)) { continue }
            let weekday = cal.component(.weekday, from: day)
            let key = Fmt.dayKey(day)
            guard let first = data.courses
                .filter({ $0.weekday == weekday && !data.skippedClasses.contains("\(key)|\($0.id.uuidString)") })
                .min(by: { $0.startMinute < $1.startMinute })
            else { continue }
            let classStart = Fmt.date(forMinute: first.startMinute, on: day)
            if classStart <= now { continue }
            let alreadyDone = data.sessions.contains { s in
                s.seated != nil && s.courseID == first.id && (s.classStart.map { cal.isDate($0, inSameDayAs: day) } ?? false)
            }
            if alreadyDone { continue }
            result.append(Commute(courseID: first.id, title: first.title, roomID: first.roomID, classStart: classStart))
        }
        return result
    }

    /// A practice run in progress: a door-to-seat measurement not tied to a class.
    var activePractice: CommuteSession? {
        guard let s = activeSession, s.classStart == nil else { return nil }
        return s
    }

    /// Starts measuring a route now (leaving `originID`, ending seated in `roomID`).
    func startPractice(from originID: UUID, to roomID: UUID) {
        guard activeSession == nil else { return }
        let session = CommuteSession(originID: originID, roomID: roomID, leftHome: .now, note: "Practice run")
        update { d in
            d.sessions.append(session)
            d.activeSessionID = session.id
        }
    }

    /// The commute in progress, or else the next one.
    var nextCommute: Commute? {
        if let s = activeSession, let start = s.classStart {
            return Commute(courseID: s.courseID, title: courseTitle(s.courseID) ?? "Class",
                           roomID: s.roomID, classStart: start)
        }
        return upcomingCommutes().first
    }

    func plan(for commute: Commute) -> DayPlan {
        Planner.plan(classStart: commute.classStart, roomID: commute.roomID, originID: currentOriginID,
                     settings: data.settings, sessions: data.sessions, rooms: data.rooms)
    }

    var currentPlan: DayPlan? {
        nextCommute.map { plan(for: $0) }
    }

    /// The next main step to record in the active commute (or the first step if none).
    var nextStep: Step {
        guard let s = activeSession else { return .prepStart }
        let lastIndex = Step.mainFlow.lastIndex { s.time($0) != nil } ?? -1
        return lastIndex + 1 < Step.mainFlow.count ? Step.mainFlow[lastIndex + 1] : .seated
    }

    // MARK: Timetable and rooms

    /// Returns the ID of the room with this building and name, creating it if needed.
    func roomID(name: String, building: String) -> UUID {
        func squeezed(_ s: String) -> String { s.filter { !$0.isWhitespace }.lowercased() }
        let key = squeezed(Room(name: name, building: building).displayName)
        if let existing = data.rooms.first(where: { squeezed($0.displayName) == key }) {
            return existing.id
        }
        let room = Room(name: name, building: building)
        var d = data
        d.rooms.append(room)
        data = d
        return room.id
    }

    func saveCourses(_ courses: [Course]) {
        update { d in
            for course in courses {
                if let i = d.courses.firstIndex(where: { $0.id == course.id }) {
                    d.courses[i] = course
                } else {
                    d.courses.append(course)
                }
            }
        }
    }

    func deleteCourses(_ ids: Set<UUID>) {
        update { d in d.courses.removeAll { ids.contains($0.id) } }
    }

    func replaceTimetable(with courses: [Course]) {
        update { d in d.courses = courses }
    }

    // MARK: Places

    func setCurrentOrigin(_ id: UUID) {
        guard activeSession == nil else { return }
        update { d in d.currentOriginID = id }
    }

    func addOrigin(named name: String) {
        update { d in d.origins.append(Origin(name: name)) }
    }

    func renameOrigin(_ id: UUID, to name: String) {
        var d = data
        guard let i = d.origins.firstIndex(where: { $0.id == id }) else { return }
        d.origins[i].name = name
        data = d
    }

    /// Records keep the deleted place's ID; they simply stop matching any place.
    func deleteOrigins(_ ids: Set<UUID>) {
        guard data.origins.count > ids.count else { return }
        update { d in
            d.origins.removeAll { ids.contains($0.id) }
            if let current = d.currentOriginID, ids.contains(current) {
                d.currentOriginID = d.origins.first?.id
            }
        }
    }

    // MARK: Plan settings and days off

    func updateSettings(_ change: (inout PlanSettings) -> Void) {
        update { d in change(&d.settings) }
    }

    func skip(dayKey: String) {
        update { d in if !d.skippedDays.contains(dayKey) { d.skippedDays.append(dayKey) } }
    }

    /// Not attending this class on this day: the day's next class becomes the commute.
    func skipClass(_ commute: Commute) {
        guard let courseID = commute.courseID else { return }
        let key = "\(commute.dayKey)|\(courseID.uuidString)"
        update { d in if !d.skippedClasses.contains(key) { d.skippedClasses.append(key) } }
    }

    func clearSkippedDays() {
        update { d in
            d.skippedDays.removeAll()
            d.skippedClasses.removeAll()
        }
    }

    // MARK: Recording

    /// Records a step now. Returns a message when the tap can't be saved.
    @discardableResult
    func record(_ step: Step, at date: Date = .now) -> String? {
        var d = data
        var session: CommuteSession
        if let id = d.activeSessionID, let existing = d.sessions.first(where: { $0.id == id }) {
            session = existing
        } else {
            guard let commute = nextCommute else { return "Add your timetable first." }
            // A commute keeps its class, room and starting place even if the timetable changes later.
            session = CommuteSession(courseID: commute.courseID, originID: currentOriginID,
                                     roomID: commute.roomID, classStart: commute.classStart,
                                     plannedLeave: currentPlan?.leave)
        }
        if let already = session.time(step) {
            return "\(step.title) was already recorded at \(Fmt.clock(already)). You can edit it in Records."
        }
        session.set(step, date)
        if let problem = session.orderProblem { return problem }

        if let i = d.sessions.firstIndex(where: { $0.id == session.id }) {
            d.sessions[i] = session
        } else {
            d.sessions.append(session)
        }
        d.activeSessionID = (step == .seated) ? nil : session.id
        data = d
        rescheduleNotifications()
        return nil
    }

    /// Removes the most recent mark of the active commute.
    func undoLast() {
        update { d in
            guard let id = d.activeSessionID, let i = d.sessions.firstIndex(where: { $0.id == id }) else { return }
            var s = d.sessions[i]
            if let last = Step.allCases.last(where: { s.time($0) != nil }) {
                s.set(last, nil)
            }
            if s.isEmpty {
                d.sessions.remove(at: i)
                d.activeSessionID = nil
            } else {
                d.sessions[i] = s
            }
        }
    }

    /// Throws away the commute in progress.
    func discardActive() {
        update { d in
            guard let id = d.activeSessionID else { return }
            d.sessions.removeAll { $0.id == id }
            d.activeSessionID = nil
        }
    }

    func updateSession(_ session: CommuteSession) {
        update { d in
            guard let i = d.sessions.firstIndex(where: { $0.id == session.id }) else { return }
            d.sessions[i] = session
            if session.seated != nil, d.activeSessionID == session.id {
                d.activeSessionID = nil
            }
        }
    }

    func deleteSessions(_ ids: Set<UUID>) {
        update { d in
            d.sessions.removeAll { ids.contains($0.id) }
            if let active = d.activeSessionID, ids.contains(active) {
                d.activeSessionID = nil
            }
        }
    }

    // MARK: Sample mode

    func setSampleMode(_ on: Bool) {
        isSampleMode = on
        UserDefaults.standard.set(on, forKey: "sampleMode")
        rescheduleNotifications()
    }

    func resetSampleData() {
        sample = SampleData.make()
        save()
        rescheduleNotifications()
    }

    // MARK: Notifications

    /// Schedules reminders for the next few commutes from the current place.
    func rescheduleNotifications() {
        var commutes: [Commute] = []
        if let next = nextCommute { commutes.append(next) }
        for c in upcomingCommutes() where !commutes.contains(where: { $0.id == c.id }) {
            commutes.append(c)
        }
        // A practice run is not a commute: it must not cancel the next class's reminders.
        let commuteSession = activeSession.flatMap { $0.classStart == nil ? nil : $0 }
        let activeDone = Set(Step.allCases.filter { commuteSession?.time($0) != nil })
        let entries = commutes.prefix(7).enumerated().map { index, commute in
            Notifier.Entry(key: commute.dayKey, title: commute.title, plan: plan(for: commute),
                           roomName: roomName(commute.roomID),
                           done: (index == 0 && commuteSession != nil) ? activeDone : [])
        }
        Notifier.reschedule(entries)
    }

    // MARK: Export

    /// All records of the current data set as CSV, so they survive a reinstall.
    func csv() -> String {
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        func t(_ d: Date?) -> String { d.map { iso.string(from: $0) } ?? "" }
        func m(_ s: Double?) -> String { s.map { String(format: "%.1f", $0 / 60) } ?? "" }
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }

        var lines = ["session_id,sample,from,class,room,class_start,prep_start,ready,left_home,building_entrance,seated,prep_min,ready_to_door_min,door_to_seat_min,entrance_to_seat_min,planned_leave,note"]
        for s in data.sessions.sorted(by: { $0.referenceDate < $1.referenceDate }) {
            lines.append([
                s.id.uuidString, isSampleMode ? "yes" : "no", q(originName(s.originID)),
                q(courseTitle(s.courseID) ?? ""), q(roomName(s.roomID)),
                t(s.classStart), t(s.prepStart), t(s.ready), t(s.leftHome), t(s.entrance), t(s.seated),
                m(s.prepSeconds), m(s.doorSeconds), m(s.travelSeconds), m(s.entranceToSeatSeconds),
                t(s.plannedLeave), q(s.note)
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Persistence

    private func save() {
        AppStore.write(real, to: "real.json")
        AppStore.write(sample, to: "sample.json")
    }

    private static func url(_ name: String) -> URL {
        URL.documentsDirectory.appending(path: name)
    }

    private static func load(_ name: String) -> AppData? {
        let fileURL = url(name)
        guard let raw = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(AppData.self, from: raw) {
            return decoded
        }
        // Keep an unreadable file instead of silently losing the student's records.
        let backup = url("\(name).unreadable-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.copyItem(at: fileURL, to: backup)
        return nil
    }

    private static func write(_ value: AppData, to name: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let raw = try? encoder.encode(value) else { return }
        try? raw.write(to: url(name), options: .atomic)
    }
}
