import CoreLocation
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
        // Trips now end at the building: drop the seat times that were only estimated.
        for i in d.sessions.indices where d.sessions[i].autoSeated {
            if d.sessions[i].entrance != nil { d.sessions[i].seated = nil }
            d.sessions[i].autoSeated = false
        }
        for i in d.sessions.indices where d.sessions[i].note == "No arrival detected — add the seat time" {
            d.sessions[i].note = AppStore.noArrivalNote
        }
        // Version 2.0 could attach a trip to the next day's class; such records become plain trips.
        let cal = Calendar.current
        for i in d.sessions.indices {
            if let start = d.sessions[i].classStart, let mark = d.sessions[i].leftHome ?? d.sessions[i].seated,
               !cal.isDate(start, inSameDayAs: mark) {
                d.sessions[i].classStart = nil
                d.sessions[i].courseID = nil
                d.sessions[i].plannedLeave = nil
                if d.sessions[i].note.isEmpty { d.sessions[i].note = "Trip (no class)" }
            }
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

    /// The class each upcoming school day is commuted for, skipping days off and skipped classes.
    /// Future days: the first class. Today: the next class that hasn't started yet —
    /// unless the student already arrived at school today.
    func upcomingCommutes(from now: Date = .now, days: Int = 8, in source: AppData? = nil) -> [Commute] {
        let data = source ?? self.data
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var result: [Commute] = []
        for offset in 0..<days {
            guard let day = cal.date(byAdding: .day, value: offset, to: today) else { continue }
            let key = Fmt.dayKey(day)
            if data.skippedDays.contains(key) { continue }
            // Already at school that day (arrived for a class and not back home since):
            // no more commute that day. Going home between classes starts a new commute.
            let arrived = data.sessions.contains { s in
                guard let arrival = s.arrival, s.classStart != nil, cal.isDate(arrival, inSameDayAs: day) else { return false }
                if let back = data.lastReturnHome, back > arrival { return false }
                return true
            }
            if arrived { continue }
            let weekday = cal.component(.weekday, from: day)
            let candidates = data.courses
                .filter { $0.weekday == weekday && $0.plansCommute
                    && !data.skippedClasses.contains("\(key)|\($0.id.uuidString)") }
                .map { (course: $0, start: Fmt.date(forMinute: data.timeChanges["\(key)|\($0.id.uuidString)"] ?? $0.startMinute, on: day)) }
                .filter { $0.start > now }
                .sorted { $0.start < $1.start }
            guard let next = candidates.first else { continue }
            let room = data.roomChanges["\(key)|\(next.course.id.uuidString)"] ?? next.course.roomID
            result.append(Commute(courseID: next.course.id, title: next.course.title,
                                  roomID: room, classStart: next.start))
        }
        return result
    }

    /// The class a trip starting at `time` is for: a commute within the next 3 hours, if any.
    func commute(forTripAt time: Date, in source: AppData? = nil) -> Commute? {
        upcomingCommutes(from: time, in: source).first { $0.classStart.timeIntervalSince(time) <= 3 * 3600 }
    }

    /// Getting ready can start more than 3 hours before a late-morning class. Such a tap still
    /// belongs to the day's commute when it is within an hour of the planned start-getting-ready time.
    func commute(forPrepAt time: Date) -> Commute? {
        guard let next = upcomingCommutes(from: time).first,
              Calendar.current.isDate(next.classStart, inSameDayAs: time) else { return nil }
        return time >= plan(for: next).prepStart.addingTimeInterval(-3600) ? next : nil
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

    /// Chooses where a trip in progress is going.
    func setActiveRoom(_ roomID: UUID) {
        update { d in
            guard let id = d.activeSessionID, let i = d.sessions.firstIndex(where: { $0.id == id }) else { return }
            d.sessions[i].roomID = roomID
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
                     settings: data.settings, sessions: data.sessions, rooms: data.rooms, origins: data.origins,
                     courses: data.courses)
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

    /// Changes one class meeting (an exam elsewhere, a moved lecture) for that day only.
    /// A nil room or time goes back to the timetable's.
    func changeClass(for commute: Commute, roomID: UUID?, startMinute: Int?) {
        guard let courseID = commute.courseID,
              let course = data.courses.first(where: { $0.id == courseID }) else { return }
        let key = "\(commute.dayKey)|\(courseID.uuidString)"
        let today = Fmt.dayKey(.now)
        let day = Calendar.current.startOfDay(for: commute.classStart)
        update { d in
            d.roomChanges = d.roomChanges.filter { String($0.key.prefix(10)) >= today }
            d.timeChanges = d.timeChanges.filter { String($0.key.prefix(10)) >= today }
            d.roomChanges[key] = (roomID == course.roomID) ? nil : roomID
            d.timeChanges[key] = (startMinute == course.startMinute) ? nil : startMinute
            // A trip already heading to this class follows the change.
            if let id = d.activeSessionID, let i = d.sessions.firstIndex(where: { $0.id == id }),
               d.sessions[i].courseID == courseID, d.sessions[i].seated == nil,
               let start = d.sessions[i].classStart, Fmt.dayKey(start) == commute.dayKey {
                d.sessions[i].roomID = roomID ?? course.roomID
                d.sessions[i].classStart = Fmt.date(forMinute: startMinute ?? course.startMinute, on: day)
            }
        }
    }

    func isChanged(_ commute: Commute) -> Bool {
        guard let courseID = commute.courseID else { return false }
        let key = "\(commute.dayKey)|\(courseID.uuidString)"
        return data.roomChanges[key] != nil || data.timeChanges[key] != nil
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
        } else if step == .seated, let recent = d.sessions.last(where: { s in
            s.seated == nil && (s.entrance.map { $0 <= date && date.timeIntervalSince($0) < 3600 } ?? false)
        }) {
            // Seated after the trip already ended at the building: add the seat time to that trip.
            session = recent
        } else if let commute = self.commute(forTripAt: date)
                    ?? (step == .prepStart || step == .ready ? self.commute(forPrepAt: date) : nil) {
            // A commute keeps its class, room and starting place even if the timetable changes later.
            session = CommuteSession(courseID: commute.courseID, originID: currentOriginID,
                                     roomID: commute.roomID, classStart: commute.classStart,
                                     plannedLeave: plan(for: commute).leave)
        } else {
            // No class in the next 3 hours: a trip. Its room is set on arrival or chosen on Today.
            session = CommuteSession(originID: currentOriginID, roomID: UUID(), note: "Trip (no class)")
        }
        if let already = session.time(step) {
            return "\(step.title) was already recorded at \(Fmt.clock(already)). You can edit it in Records."
        } else {
            session.set(step, date)
        }
        if let problem = session.orderProblem { return problem }

        if let i = d.sessions.firstIndex(where: { $0.id == session.id }) {
            d.sessions[i] = session
        } else {
            d.sessions.append(session)
        }
        d.activeSessionID = (step == .seated) ? nil : session.id
        data = d
        rescheduleNotifications()
        if step == .leftHome, !isSampleMode {
            notifyDeparture(session)
            TripTracker.shared.startIfNeeded()
        }
        if step == .seated, !isSampleMode { fillWalkingData() }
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
            let old = d.sessions[i]
            d.sessions[i] = session
            if session.arrival != nil, session.note == AppStore.noArrivalNote { d.sessions[i].note = "" }
            // An arrival or seat time set by hand ends the trip in progress.
            if session.seated != nil || (session.entrance != nil && session.entrance != old.entrance),
               d.activeSessionID == session.id {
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
        guard !isSampleMode else { return }
        let wakeups = entries.enumerated().compactMap { index, entry -> (title: String, at: Date)? in
            (index == 0 && commuteSession != nil) ? nil : (entry.title, entry.plan.prepStart)
        }
        WakeAlarm.shared.sync(wakeups, enabled: data.settings.wakeAlarm)
    }

    // MARK: Export

    /// All records of the current data set as CSV, so they survive a reinstall.
    func csv() -> String {
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        func t(_ d: Date?) -> String { d.map { iso.string(from: $0) } ?? "" }
        func m(_ s: Double?) -> String { s.map { String(format: "%.1f", $0 / 60) } ?? "" }
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }

        var lines = ["session_id,sample,from,class,room,class_start,prep_start,ready,left_home,building_entrance,seated,prep_min,ready_to_door_min,door_to_building_min,entrance_to_seat_min,planned_leave,note"]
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

    // MARK: Locations

    /// Rooms grouped by building: one location per building.
    struct BuildingGroup: Identifiable {
        let id: String
        let name: String
        let roomIDs: [UUID]
        let coordinate: CLLocationCoordinate2D?
    }

    static func buildingKey(_ room: Room) -> String {
        let b = room.building.filter { !$0.isWhitespace }.lowercased()
        return b.isEmpty ? "room-\(room.id.uuidString)" : b
    }

    var buildingGroups: [BuildingGroup] {
        var order: [String] = []
        var rooms: [String: [Room]] = [:]
        for room in data.rooms {
            let key = AppStore.buildingKey(room)
            if rooms[key] == nil { order.append(key) }
            rooms[key, default: []].append(room)
        }
        return order.map { key in
            let list = rooms[key] ?? []
            let located = list.first { $0.latitude != nil && $0.longitude != nil }
            let name = list.first.map { $0.building.isEmpty ? $0.displayName : $0.building } ?? key
            return BuildingGroup(id: key, name: name, roomIDs: list.map(\.id),
                                 coordinate: located.map { CLLocationCoordinate2D(latitude: $0.latitude!, longitude: $0.longitude!) })
        }
    }

    func buildingGroup(ofRoom roomID: UUID?) -> BuildingGroup? {
        guard let room = room(roomID) else { return nil }
        let key = AppStore.buildingKey(room)
        return buildingGroups.first { $0.id == key }
    }

    func setOriginLocation(_ id: UUID, _ coordinate: CLLocationCoordinate2D) {
        update { d in
            guard let i = d.origins.firstIndex(where: { $0.id == id }) else { return }
            d.origins[i].latitude = coordinate.latitude
            d.origins[i].longitude = coordinate.longitude
        }
        LocationMonitor.shared.refresh()
    }

    func setBuildingLocation(_ groupID: String, _ coordinate: CLLocationCoordinate2D) {
        update { d in
            for i in d.rooms.indices where AppStore.buildingKey(d.rooms[i]) == groupID {
                d.rooms[i].latitude = coordinate.latitude
                d.rooms[i].longitude = coordinate.longitude
            }
        }
        LocationMonitor.shared.refresh()
    }

    /// Regions to watch (real data only): each place you leave from and each class building.
    /// The ID includes the coordinate, so moving a pin replaces the region.
    func regionConditions() -> [String: (center: CLLocationCoordinate2D, radius: Double)] {
        var result: [String: (center: CLLocationCoordinate2D, radius: Double)] = [:]
        guard real.settings.autoTracking else { return result }
        func tag(_ lat: Double, _ lon: Double) -> String { String(format: "%.5f|%.5f", lat, lon) }
        for origin in real.origins {
            guard let lat = origin.latitude, let lon = origin.longitude else { continue }
            result["o|\(origin.id.uuidString)|\(tag(lat, lon))"] =
                (CLLocationCoordinate2D(latitude: lat, longitude: lon), LocationMonitor.radius)
        }
        let homes = real.origins.compactMap { o -> CLLocation? in
            guard let lat = o.latitude, let lon = o.longitude else { return nil }
            return CLLocation(latitude: lat, longitude: lon)
        }
        var seen = Set<String>()
        for room in real.rooms {
            guard let lat = room.latitude, let lon = room.longitude,
                  seen.insert(AppStore.buildingKey(room)).inserted else { continue }
            let radius = AppStore.buildingRadius(at: CLLocation(latitude: lat, longitude: lon), homes: homes)
            result["b|\(room.id.uuidString)|\(tag(lat, lon))|r\(Int(radius))"] =
                (CLLocationCoordinate2D(latitude: lat, longitude: lon), radius)
        }
        return result
    }

    /// A building's region shrinks when it would overlap a place you leave from, so leaving
    /// home is not mistaken for arriving (a class building a few minutes' walk from home).
    /// 150 m normally, never below 60 m; the GPS arrival check (60 m) still applies.
    static func buildingRadius(at building: CLLocation, homes: [CLLocation]) -> Double {
        guard let nearest = homes.map({ $0.distance(from: building) }).min() else {
            return LocationMonitor.buildingRadius
        }
        let room = nearest - LocationMonitor.radius - 20
        return min(LocationMonitor.buildingRadius, max(60, (room / 10).rounded(.down) * 10))
    }

    /// Minutes it takes to walk across the region edge (the event fires at the edge, not the door).
    private var edgeMinutes: Double { LocationMonitor.radius / Planner.walkingMetersPerMinute }

    /// Applies a change to real data (automatic tracking never writes sample data).
    private func updateReal(_ change: (inout AppData) -> Void) {
        var d = real
        change(&d)
        real = d
        save()
        rescheduleNotifications()
    }

    /// Recent tracking events, newest first, to see what automatic tracking noticed.
    private(set) var trackingLog: [String] = UserDefaults.standard.stringArray(forKey: "trackingLog") ?? []

    func log(_ line: String, at date: Date = .now) {
        let entry = "\(date.formatted(.dateTime.month(.abbreviated).day().hour().minute().second())) · \(line)"
        trackingLog = Array(([entry] + trackingLog).prefix(60))
        UserDefaults.standard.set(trackingLog, forKey: "trackingLog")
    }

    private func regionName(_ kind: String, _ id: UUID) -> String {
        kind == "o" ? originName(id) : (real.rooms.first { $0.id == id }.map { $0.building.isEmpty ? $0.displayName : $0.building } ?? "building")
    }

    /// Called for each region event, also when iOS wakes the app in the background.
    func handleRegionEvent(identifier: String, inside: Bool, at date: Date) {
        let parts = identifier.split(separator: "|").map(String.init)
        guard parts.count >= 2, let id = UUID(uuidString: parts[1]) else { return }
        // The first report for a region is where you are when it starts being watched
        // (after install or a location change), not a move: record it, don't act on it.
        // Repeats of the same state are ignored too.
        // On relaunch CLMonitor re-reports a region's last change with its original (old) date,
        // which can arrive after the classic monitor already reported a newer change: a stale
        // "Entered home" once undid a departure. Reports older than the last change are ignored.
        let defaults = UserDefaults.standard
        var stateDates = defaults.dictionary(forKey: "regionStateDates") as? [String: Double] ?? [:]
        if let last = stateDates[identifier], date.timeIntervalSince1970 < last - 1 { return }
        var states = defaults.dictionary(forKey: "regionStates") as? [String: Bool] ?? [:]
        let previous = states[identifier]
        states[identifier] = inside
        defaults.set(states, forKey: "regionStates")
        if previous != inside {
            stateDates[identifier] = date.timeIntervalSince1970
            defaults.set(stateDates, forKey: "regionStateDates")
        }
        if previous == inside { return }
        if previous == nil {
            log("\(inside ? "Inside" : "Outside") \(regionName(parts[0], id)) (start)", at: date)
            return
        }
        log("\(inside ? "Entered" : "Left") \(regionName(parts[0], id))", at: date)
        guard real.settings.autoTracking else { return }
        finishStaleTrips(now: date)
        switch (parts[0], inside) {
        case ("o", false):
            leftOrigin(id, at: date.addingTimeInterval(-edgeMinutes * 60))
            // iOS reports leaving a region late, and a bus stop inside home's region delays it
            // further. When the iPhone's motion history shows when the walk out began, use that.
            if let sessionID = activeSession?.id {
                Task {
                    if let start = await Walking.departureStart(before: date) {
                        refineDeparture(sessionID, to: start, exit: date)
                    }
                }
            }
        case ("o", true): returnedHome(id, at: date)
        case ("b", true):
            // iOS reports entering a building region late: on Dec 14 the event came at 1:56:36
            // and the student was seated by 1:57, so the event time is used as the entrance.
            arrivedAtBuilding(roomID: id, at: date)
        default: break
        }
    }

    private func leftOrigin(_ originID: UUID, at time: Date) {
        updateReal { d in
            if let id = d.activeSessionID, let i = d.sessions.firstIndex(where: { $0.id == id }) {
                // Already started by hand (e.g. "Start getting ready"): fill in the leave time.
                if d.sessions[i].leftHome == nil {
                    d.sessions[i].leftHome = time
                    d.sessions[i].originID = originID
                    d.sessions[i].autoDetected = true
                }
                return
            }
            // A class soon (within 3 hours): this is that commute. Otherwise just a trip.
            let commute = self.commute(forTripAt: time, in: d)
            var session = CommuteSession(courseID: commute?.courseID, originID: originID,
                                         roomID: commute?.roomID ?? UUID(), classStart: commute?.classStart,
                                         leftHome: time, note: commute == nil ? "Trip (no class)" : "")
            if let commute {
                session.plannedLeave = Planner.plan(classStart: commute.classStart, roomID: commute.roomID,
                                                    originID: originID, settings: d.settings, sessions: d.sessions,
                                                    rooms: d.rooms, origins: d.origins, courses: d.courses).leave
            }
            session.autoDetected = true
            d.sessions.append(session)
            d.activeSessionID = session.id
            d.currentOriginID = originID
        }
        if let active = activeSession, active.leftHome == time {
            log(active.classStart == nil ? "Trip started (no class within 3 h)" : "Commute started for \(courseTitle(active.courseID) ?? "class")")
            notifyDeparture(active)
            TripTracker.shared.startIfNeeded()
            arriveIfAlreadyNear(originID: originID, leftAt: time)
        }
    }

    /// Moves an automatically recorded departure back to when the walk out began.
    private func refineDeparture(_ sessionID: UUID, to start: Date, exit: Date) {
        var moved = false
        updateReal { d in
            guard let i = d.sessions.firstIndex(where: { $0.id == sessionID }), d.sessions[i].autoDetected,
                  let left = d.sessions[i].leftHome, start < left, exit.timeIntervalSince(start) <= 15 * 60
            else { return }
            if let arrival = d.sessions[i].arrival, arrival <= start { return }
            d.sessions[i].leftHome = start
            moved = true
        }
        if moved { log("Departure moved to \(Fmt.clock(start)) (walk started)") }
    }

    /// A class building close to home can have its region overlap home's, so its "entered"
    /// comes before "left home" and no entry follows. If a building was entered in the last
    /// 30 minutes and you are still in its region, count the trip as heading there: arrival is
    /// estimated from the walking distance (and moves if another building follows).
    private func arriveIfAlreadyNear(originID: UUID, leftAt time: Date) {
        let defaults = UserDefaults.standard
        let states = defaults.dictionary(forKey: "regionStates") as? [String: Bool] ?? [:]
        let dates = defaults.dictionary(forKey: "regionStateDates") as? [String: Double] ?? [:]
        var near: (id: UUID, entered: Date)?
        for (key, inside) in states where inside && key.hasPrefix("b|") {
            let parts = key.split(separator: "|")
            guard parts.count >= 2, let id = UUID(uuidString: String(parts[1])), let t = dates[key] else { continue }
            let entered = Date(timeIntervalSince1970: t)
            guard entered > time.addingTimeInterval(-30 * 60) else { continue }
            if near == nil || entered > near!.entered { near = (id, entered) }
        }
        guard let near, let room = real.rooms.first(where: { $0.id == near.id }),
              let lat = room.latitude, let lon = room.longitude,
              let origin = real.origins.first(where: { $0.id == originID }),
              let olat = origin.latitude, let olon = origin.longitude else { return }
        let meters = CLLocation(latitude: olat, longitude: olon).distance(from: CLLocation(latitude: lat, longitude: lon))
        let walk = meters * Planner.detourFactor / Planner.walkingMetersPerMinute * 60
        log("Already near \(regionName("b", near.id)) when leaving")
        arrivedAtBuilding(roomID: near.id, at: max(time.addingTimeInterval(max(walk, 60)), near.entered))
    }

    /// Came back home without an arrival being detected. Short outings (under 10 minutes) are
    /// dropped; longer ones are kept as incomplete trips so the arrival can be added later.
    private func returnedHome(_ originID: UUID, at date: Date) {
        // The event time, not now: iOS can deliver a region event late (app woken in the background).
        updateReal { d in d.lastReturnHome = date }
        updateReal { d in
            guard let id = d.activeSessionID, let i = d.sessions.firstIndex(where: { $0.id == id }),
                  d.sessions[i].autoDetected, d.sessions[i].originID == originID,
                  d.sessions[i].entrance == nil, d.sessions[i].seated == nil else { return }
            d.activeSessionID = nil
            if let left = d.sessions[i].leftHome, date.timeIntervalSince(left) < 10 * 60 {
                d.sessions.remove(at: i)
            } else {
                d.sessions[i].note = AppStore.noArrivalNote
            }
        }
    }

    static let noArrivalNote = "No arrival detected — add the arrival time"

    /// The real trip in progress that has left but not yet arrived.
    var tripAwaitingArrival: CommuteSession? {
        guard let id = real.activeSessionID, let s = real.sessions.first(where: { $0.id == id }),
              s.leftHome != nil, s.entrance == nil, s.seated == nil else { return nil }
        return s
    }

    /// A room in the class building nearest to `coordinate`, if within `meters` of its pin.
    func building(near coordinate: CLLocationCoordinate2D, within meters: Double) -> UUID? {
        let here = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        var best: (id: UUID, distance: Double)?
        for room in real.rooms {
            guard let lat = room.latitude, let lon = room.longitude else { continue }
            let d = here.distance(from: CLLocation(latitude: lat, longitude: lon))
            if d <= meters, d < (best?.distance ?? .infinity) { best = (room.id, d) }
        }
        return best?.id
    }

    func arrivedByGPS(roomID: UUID, at time: Date) {
        log("Near \(regionName("b", roomID)) (GPS)", at: time)
        arrivedAtBuilding(roomID: roomID, at: time)
    }


    /// The room a session's class meets in that day (a one-day change included), if it is for a class.
    private static func plannedRoomID(_ s: CommuteSession, in d: AppData) -> UUID? {
        guard let courseID = s.courseID, let start = s.classStart,
              let course = d.courses.first(where: { $0.id == courseID }) else { return nil }
        return d.roomChanges["\(Fmt.dayKey(start))|\(courseID.uuidString)"] ?? course.roomID
    }

    /// Reaching a class building ends the trip. Walking across campus passes other buildings
    /// first, so an arrival moves to a later building reached
    /// within 20 minutes, unless it is already the class's own building.
    private func arrivedAtBuilding(roomID representative: UUID, at time: Date) {
        var moved = false
        updateReal { d in
            guard let id = d.activeSessionID, let i = d.sessions.firstIndex(where: { $0.id == id }),
                  let left = d.sessions[i].leftHome, d.sessions[i].seated == nil,
                  time > left, time.timeIntervalSince(left) < 2 * 3600,
                  let rep = d.rooms.first(where: { $0.id == representative }) else { return }
            let key = AppStore.buildingKey(rep)
            let planned = AppStore.plannedRoomID(d.sessions[i], in: d)
            let plannedKey = planned.flatMap { p in d.rooms.first { $0.id == p } }.map { AppStore.buildingKey($0) }
            if let entrance = d.sessions[i].entrance {
                guard time > entrance, time.timeIntervalSince(entrance) < 20 * 60,
                      let current = d.rooms.first(where: { $0.id == d.sessions[i].roomID }),
                      AppStore.buildingKey(current) != key, AppStore.buildingKey(current) != plannedKey else { return }
                moved = true
            }
            if let planned, plannedKey == key {
                d.sessions[i].roomID = planned
            } else {
                let roomsHere = d.rooms.filter { AppStore.buildingKey($0) == key }.map(\.id)
                if !roomsHere.contains(d.sessions[i].roomID) {
                    // Went to a different building than planned (or a trip with no class): use this building.
                    d.sessions[i].roomID = representative
                }
            }
            d.sessions[i].entrance = time
            d.sessions[i].autoDetected = true
        }
        if activeSession?.entrance == time { log(moved ? "Arrival moved here" : "Arrival recorded") }
    }

    /// Closes trips that are done: an arrival 20 minutes old (it can no longer move), or a trip with no
    /// arrival after 2 hours (discarded — probably not a trip to class).
    func finishStaleTrips(now: Date = .now) {
        guard let id = real.activeSessionID, let s = real.sessions.first(where: { $0.id == id }) else { return }
        if let entrance = s.entrance, s.seated == nil, now.timeIntervalSince(entrance) > 20 * 60 {
            updateReal { d in d.activeSessionID = nil }
            fillWalkingData()
        } else if s.autoDetected, s.entrance == nil, let left = s.leftHome, now.timeIntervalSince(left) > 2 * 3600 {
            // Keep it: the arrival may just have been missed (e.g. dropped off outside the region).
            updateReal { d in
                d.activeSessionID = nil
                if let i = d.sessions.firstIndex(where: { $0.id == id }) { d.sessions[i].note = AppStore.noArrivalNote }
            }
            log("Trip closed without an arrival")
        }
    }

    // MARK: Walking pace

    /// The student's usual pace (meters per minute) from trips walked at normal pace;
    /// 80 m/min until there are two such trips.
    var usualPace: Double {
        let paces = real.sessions.filter { $0.isWalk && ($0.effort == nil || $0.effort == .normal) }
            .compactMap(\.pace).sorted()
        guard paces.count >= 2 else { return Planner.walkingMetersPerMinute }
        return paces[paces.count / 2]
    }

    static func classify(pace: Double, usual: Double) -> Effort {
        let ratio = pace / usual
        if ratio >= 1.15 { return .rushed }
        if ratio <= 0.85 { return .relaxed }
        return .normal
    }

    /// For finished trips from the last 7 days: fetches steps and distance, detects a bus or car
    /// ride, and sets the effort automatically (unless the student chose it).
    func fillWalkingData() {
        guard Walking.isAvailable, !Walking.isDenied else { return }
        let weekAgo = Date().addingTimeInterval(-7 * 24 * 3600)
        let todo = real.sessions.filter { s in
            (s.walkedMeters == nil || s.mode == nil) && s.id != real.activeSessionID
                && (s.leftHome.map { $0 > weekAgo } ?? false) && s.walkEnd != nil
        }
        guard !todo.isEmpty else { return }
        Task {
            for s in todo {
                guard let start = s.leftHome, let end = s.walkEnd else { continue }
                let walk = await Walking.query(from: start, to: end)
                let vehicle = await Walking.vehicleMinutes(from: start, to: end)
                updateReal { d in
                    guard let i = d.sessions.firstIndex(where: { $0.id == s.id }) else { return }
                    if let walk {
                        d.sessions[i].steps = walk.steps
                        d.sessions[i].walkedMeters = walk.meters
                    }
                    if let vehicle, d.sessions[i].mode == nil || d.sessions[i].modeIsAuto {
                        d.sessions[i].mode = vehicle >= 2 ? .vehicle : .walk
                        d.sessions[i].modeIsAuto = true
                    }
                    if d.sessions[i].mode == .vehicle, d.sessions[i].effortIsAuto {
                        // Pace means nothing on a bus ride.
                        d.sessions[i].effort = nil
                        d.sessions[i].effortIsAuto = false
                    }
                }
                guard let updated = real.sessions.first(where: { $0.id == s.id }), updated.isWalk,
                      let pace = updated.pace else { continue }
                let effort = AppStore.classify(pace: pace, usual: usualPace)
                updateReal { d in
                    guard let i = d.sessions.firstIndex(where: { $0.id == s.id }),
                          d.sessions[i].effort == nil || d.sessions[i].effortIsAuto else { return }
                    d.sessions[i].effort = effort
                    d.sessions[i].effortIsAuto = true
                }
            }
        }
    }

    /// The student corrects how they got there.
    func setMode(_ mode: TravelMode?, for sessionID: UUID) {
        update { d in
            guard let i = d.sessions.firstIndex(where: { $0.id == sessionID }) else { return }
            d.sessions[i].mode = mode
            d.sessions[i].modeIsAuto = false
            if mode == .vehicle { d.sessions[i].effort = nil }
        }
    }

    /// The student corrects how they walked on a trip.
    func setEffort(_ effort: Effort?, for sessionID: UUID) {
        update { d in
            guard let i = d.sessions.firstIndex(where: { $0.id == sessionID }) else { return }
            d.sessions[i].effort = effort
            d.sessions[i].effortIsAuto = false
        }
    }

    /// Right after leaving for a class: tells the pace needed to reach the building on time.
    func notifyDeparture(_ session: CommuteSession) {
        guard let left = session.leftHome, let start = session.classStart else { return }
        let commute = Commute(courseID: session.courseID, title: courseTitle(session.courseID) ?? "Class",
                              roomID: session.roomID, classStart: start)
        let plan = Planner.plan(classStart: start, roomID: session.roomID, originID: session.originID,
                                settings: real.settings, sessions: real.sessions, rooms: real.rooms, origins: real.origins,
                                courses: real.courses)
        let advice = plan.advice(leavingAt: left)
        Notifier.notifyNow(id: "dts.depart", title: "Left \(originName(session.originID)) at \(Fmt.clock(left))",
                           body: "\(advice.message) At the building by \(Fmt.clock(plan.arriveBy)) · \(commute.title) at \(Fmt.clock(plan.classStart)).")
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
