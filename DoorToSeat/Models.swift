import Foundation

/// A classroom. Travel records are grouped by room ID, so renaming keeps history.
struct Room: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var building: String
    /// Where the building is (shared by rooms in the same building).
    var latitude: Double?
    var longitude: Double?

    var displayName: String {
        building.isEmpty ? name : "\(building) \(name)".trimmingCharacters(in: .whitespaces)
    }
}

/// Where a commute starts: a dorm, a studio apartment, the family home.
struct Origin: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var latitude: Double?
    var longitude: Double?

    var hasLocation: Bool { latitude != nil && longitude != nil }
}

/// A class that repeats every week.
struct Course: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var roomID: UUID
    /// Calendar weekday: 1 = Sunday, 2 = Monday … 7 = Saturday.
    var weekday: Int
    /// Minutes after midnight, e.g. 540 = 9:00.
    var startMinute: Int
    /// False for classes you don't commute to from home (e.g. volunteering on site).
    var isCommute: Bool?

    var startText: String { Fmt.clock(minute: startMinute) }
    var plansCommute: Bool { isCommute ?? true }
}

/// Version 1 stored a single dated class. Kept only to migrate old data.
struct ClassPlan: Codable, Hashable {
    var id = UUID()
    var title: String
    var start: Date
    var roomID: UUID
    var seatBufferMinutes: Int = 5
    var initialPrepMinutes: Int = 30
    var initialDoorMinutes: Int = 5
    var initialTravelMinutes: Int = 30
}

/// How cautious the plan is.
enum PlanMode: String, Codable, CaseIterable, Identifiable {
    case usual, safe

    var id: String { rawValue }

    var title: String {
        switch self {
        case .usual: return "Usual"
        case .safe: return "Safe"
        }
    }

    var detail: String {
        switch self {
        case .usual: return "Plans with your typical times (median of recent records)."
        case .safe: return "Plans for your slower days (80th percentile of recent records)."
        }
    }
}

struct PlanSettings: Codable, Hashable {
    /// Minutes before class the student wants to reach the building (0 = when class starts).
    var seatBufferMinutes = 5
    /// First estimates, used until a segment has 3 valid records.
    var initialPrepMinutes = 30
    var initialDoorMinutes = 5
    var initialTravelMinutes = 30
    var mode: PlanMode = .usual
    /// Record leaving home and arriving at the building automatically (location, Always).
    var autoTracking = true
    /// Minutes from the building entrance to sitting down, used after an automatic arrival.
    var insideMinutes = 3
    /// Ring a real alarm (AlarmKit) when it is time to start getting ready.
    var wakeAlarm = false

    enum CodingKeys: String, CodingKey {
        case seatBufferMinutes, initialPrepMinutes, initialDoorMinutes, initialTravelMinutes, mode
        case autoTracking, insideMinutes, wakeAlarm
    }
}

extension PlanSettings {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seatBufferMinutes = try c.decodeIfPresent(Int.self, forKey: .seatBufferMinutes) ?? 5
        initialPrepMinutes = try c.decodeIfPresent(Int.self, forKey: .initialPrepMinutes) ?? 30
        initialDoorMinutes = try c.decodeIfPresent(Int.self, forKey: .initialDoorMinutes) ?? 5
        initialTravelMinutes = try c.decodeIfPresent(Int.self, forKey: .initialTravelMinutes) ?? 30
        mode = try c.decodeIfPresent(PlanMode.self, forKey: .mode) ?? .usual
        autoTracking = try c.decodeIfPresent(Bool.self, forKey: .autoTracking) ?? true
        insideMinutes = try c.decodeIfPresent(Int.self, forKey: .insideMinutes) ?? 3
        wakeAlarm = try c.decodeIfPresent(Bool.self, forKey: .wakeAlarm) ?? false
    }
}

/// How fast the student walked on a trip, compared with their usual pace.
enum Effort: String, Codable, CaseIterable, Identifiable {
    case relaxed, normal, rushed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .relaxed: return "Relaxed"
        case .normal: return "Normal"
        case .rushed: return "Rushed"
        }
    }

    /// Converts a trip's time to what it would have taken at normal pace.
    var normalizingFactor: Double {
        switch self {
        case .relaxed: return 0.9
        case .normal: return 1.0
        case .rushed: return 1.15
        }
    }
}

/// How the student got there.
enum TravelMode: String, Codable, CaseIterable, Identifiable {
    case walk, vehicle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .walk: return "Walk"
        case .vehicle: return "Bus or car"
        }
    }
}

/// The moments a student records on a commute morning, in order.
enum Step: String, Codable, CaseIterable, Identifiable {
    case prepStart, ready, leftHome, entrance, seated

    var id: String { rawValue }

    var title: String {
        switch self {
        case .prepStart: return "Start getting ready"
        case .ready: return "Ready"
        case .leftHome: return "Leave home"
        case .entrance: return "Building entrance"
        case .seated: return "Seated"
        }
    }

    var symbol: String {
        switch self {
        case .prepStart: return "alarm"
        case .ready: return "checkmark.circle"
        case .leftHome: return "door.left.hand.open"
        case .entrance: return "building.2"
        case .seated: return "chair"
        }
    }

    /// Steps shown as main buttons. The building entrance is an optional experiment mark.
    static let mainFlow: [Step] = [.prepStart, .ready, .leftHome, .seated]
}

/// One real commute: from starting to get ready to sitting down in class.
struct CommuteSession: Identifiable, Codable, Hashable {
    var id = UUID()
    /// Version 1 class ID (unused after migration).
    var classID: UUID?
    var courseID: UUID?
    var originID: UUID?
    var roomID: UUID
    var classStart: Date?
    var prepStart: Date?
    var ready: Date?
    var leftHome: Date?
    var entrance: Date?
    var seated: Date?
    /// The recommended leave time when this commute started, before this day's
    /// result could affect the estimate.
    var plannedLeave: Date?
    var note: String = ""
    /// Leaving or arriving was detected by location rather than tapped.
    var autoDetected = false
    /// Old versions estimated the seat time (arrival + a few minutes). Kept only to migrate old data.
    var autoSeated = false
    /// Walking measured by the iPhone between leaving and arriving.
    var steps: Int?
    var walkedMeters: Double?
    /// Pace compared with the student's usual; set automatically or corrected by hand.
    var effort: Effort?
    var effortIsAuto = false
    /// Walk or vehicle, detected from the iPhone's motion activity or chosen by hand.
    var mode: TravelMode?
    var modeIsAuto = false

    enum CodingKeys: String, CodingKey {
        case id, classID, courseID, originID, roomID, classStart
        case prepStart, ready, leftHome, entrance, seated, plannedLeave, note
        case autoDetected, autoSeated, steps, walkedMeters, effort, effortIsAuto, mode, modeIsAuto
    }

    /// End of the outdoor walk: the building entrance if known, otherwise the seat.
    var walkEnd: Date? { entrance ?? seated }

    /// Walking pace in meters per minute, when the iPhone measured the walk.
    var pace: Double? {
        guard let meters = walkedMeters, meters >= 100, let left = leftHome, let end = walkEnd,
              end.timeIntervalSince(left) > 60 else { return nil }
        return meters / (end.timeIntervalSince(left) / 60)
    }

    /// Door-to-building time converted to normal pace (a rushed trip counts as a bit longer).
    var normalizedTravelSeconds: Double? {
        travelSeconds.map { $0 * (effort ?? .normal).normalizingFactor }
    }

    func time(_ step: Step) -> Date? {
        switch step {
        case .prepStart: return prepStart
        case .ready: return ready
        case .leftHome: return leftHome
        case .entrance: return entrance
        case .seated: return seated
        }
    }

    mutating func set(_ step: Step, _ date: Date?) {
        switch step {
        case .prepStart: prepStart = date
        case .ready: ready = date
        case .leftHome: leftHome = date
        case .entrance: entrance = date
        case .seated: seated = date
        }
    }

    var isEmpty: Bool { Step.allCases.allSatisfy { time($0) == nil } }

    var referenceDate: Date {
        prepStart ?? ready ?? leftHome ?? entrance ?? seated ?? classStart ?? .distantPast
    }

    // Segment durations in seconds. nil when a mark is missing or out of order.
    var prepSeconds: Double? { Self.duration(prepStart, ready) }
    var doorSeconds: Double? { Self.duration(ready, leftHome) }
    /// When the trip ended: reaching the building, or the seat time for a trip recorded by hand.
    var arrival: Date? { entrance ?? seated }
    /// Door-to-building time: leaving home until reaching the class building.
    var travelSeconds: Double? { Self.duration(leftHome, arrival) }
    var entranceToSeatSeconds: Double? { Self.duration(entrance, seated) }

    /// Minutes between the arrival target and the actual arrival. Positive = later than the target.
    func minutesLate(bufferMinutes: Int) -> Double? {
        guard let arrival, let classStart else { return nil }
        let target = classStart.addingTimeInterval(-Double(bufferMinutes) * 60)
        return arrival.timeIntervalSince(target) / 60
    }

    private static func duration(_ from: Date?, _ to: Date?) -> Double? {
        guard let from, let to, to >= from else { return nil }
        return to.timeIntervalSince(from)
    }

    /// A message if recorded times are not in step order.
    var orderProblem: String? {
        var previous: (step: Step, date: Date)?
        for step in Step.allCases {
            guard let t = time(step) else { continue }
            if let p = previous, t < p.date {
                return "\(step.title) (\(Fmt.clock(t))) is earlier than \(p.step.title) (\(Fmt.clock(p.date)))."
            }
            previous = (step, t)
        }
        return nil
    }
}

extension CommuteSession {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        classID = try c.decodeIfPresent(UUID.self, forKey: .classID)
        courseID = try c.decodeIfPresent(UUID.self, forKey: .courseID)
        originID = try c.decodeIfPresent(UUID.self, forKey: .originID)
        roomID = try c.decode(UUID.self, forKey: .roomID)
        classStart = try c.decodeIfPresent(Date.self, forKey: .classStart)
        prepStart = try c.decodeIfPresent(Date.self, forKey: .prepStart)
        ready = try c.decodeIfPresent(Date.self, forKey: .ready)
        leftHome = try c.decodeIfPresent(Date.self, forKey: .leftHome)
        entrance = try c.decodeIfPresent(Date.self, forKey: .entrance)
        seated = try c.decodeIfPresent(Date.self, forKey: .seated)
        plannedLeave = try c.decodeIfPresent(Date.self, forKey: .plannedLeave)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        autoDetected = try c.decodeIfPresent(Bool.self, forKey: .autoDetected) ?? false
        autoSeated = try c.decodeIfPresent(Bool.self, forKey: .autoSeated) ?? false
        steps = try c.decodeIfPresent(Int.self, forKey: .steps)
        walkedMeters = try c.decodeIfPresent(Double.self, forKey: .walkedMeters)
        effort = try c.decodeIfPresent(Effort.self, forKey: .effort)
        effortIsAuto = try c.decodeIfPresent(Bool.self, forKey: .effortIsAuto) ?? false
        mode = try c.decodeIfPresent(TravelMode.self, forKey: .mode)
        modeIsAuto = try c.decodeIfPresent(Bool.self, forKey: .modeIsAuto) ?? false
    }

    /// Trips that count for walking plans (not bus or car).
    var isWalk: Bool { mode != .vehicle }
}

/// The first class of a school day: the one the student commutes for.
struct Commute: Identifiable, Hashable {
    let courseID: UUID?
    let title: String
    let roomID: UUID
    let classStart: Date

    var id: String { "\(courseID?.uuidString ?? "class")-\(Int(classStart.timeIntervalSince1970))" }
    var dayKey: String { Fmt.dayKey(classStart) }
}

/// Everything the app stores. Real and sample data are kept in separate files.
struct AppData: Codable {
    static let currentVersion = 2

    var version = AppData.currentVersion
    var rooms: [Room] = []
    var origins: [Origin] = []
    var currentOriginID: UUID?
    var courses: [Course] = []
    var settings = PlanSettings()
    var sessions: [CommuteSession] = []
    var activeSessionID: UUID?
    /// Days with no commute (holidays, days off), as yyyy-MM-dd.
    var skippedDays: [String] = []
    /// Single classes the student won't attend, as "yyyy-MM-dd|courseID".
    var skippedClasses: [String] = []
    /// One-time room changes, "yyyy-MM-dd|courseID" → room for that day only.
    var roomChanges: [String: UUID] = [:]
    /// One-time start-time changes (an exam at another hour), "yyyy-MM-dd|courseID" → minute of day.
    var timeChanges: [String: Int] = [:]
    /// When the student last came back to a place they leave from (going home between classes).
    var lastReturnHome: Date?
    /// Version 1 data, migrated into `courses` and `settings` on load.
    var nextClass: ClassPlan?

    enum CodingKeys: String, CodingKey {
        case version, rooms, origins, currentOriginID, courses, settings
        case sessions, activeSessionID, skippedDays, skippedClasses, roomChanges, timeChanges, lastReturnHome, nextClass
    }
}

extension AppData {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        rooms = try c.decodeIfPresent([Room].self, forKey: .rooms) ?? []
        origins = try c.decodeIfPresent([Origin].self, forKey: .origins) ?? []
        currentOriginID = try c.decodeIfPresent(UUID.self, forKey: .currentOriginID)
        courses = try c.decodeIfPresent([Course].self, forKey: .courses) ?? []
        settings = try c.decodeIfPresent(PlanSettings.self, forKey: .settings) ?? PlanSettings()
        sessions = try c.decodeIfPresent([CommuteSession].self, forKey: .sessions) ?? []
        activeSessionID = try c.decodeIfPresent(UUID.self, forKey: .activeSessionID)
        skippedDays = try c.decodeIfPresent([String].self, forKey: .skippedDays) ?? []
        skippedClasses = try c.decodeIfPresent([String].self, forKey: .skippedClasses) ?? []
        roomChanges = try c.decodeIfPresent([String: UUID].self, forKey: .roomChanges) ?? [:]
        timeChanges = try c.decodeIfPresent([String: Int].self, forKey: .timeChanges) ?? [:]
        lastReturnHome = try c.decodeIfPresent(Date.self, forKey: .lastReturnHome)
        nextClass = try c.decodeIfPresent(ClassPlan.self, forKey: .nextClass)
    }
}
