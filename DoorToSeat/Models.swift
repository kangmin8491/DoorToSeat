import Foundation

/// A classroom. Travel records are grouped by room ID, so renaming keeps history.
struct Room: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var building: String

    var displayName: String {
        building.isEmpty ? name : "\(building) \(name)"
    }
}

/// Where a commute starts: a dorm, a studio apartment, the family home.
struct Origin: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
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

    var startText: String { Fmt.clock(minute: startMinute) }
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
    /// Minutes the student wants to be seated before class starts.
    var seatBufferMinutes = 5
    /// First estimates, used until a segment has 3 valid records.
    var initialPrepMinutes = 30
    var initialDoorMinutes = 5
    var initialTravelMinutes = 30
    var mode: PlanMode = .usual

    enum CodingKeys: String, CodingKey {
        case seatBufferMinutes, initialPrepMinutes, initialDoorMinutes, initialTravelMinutes, mode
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

    enum CodingKeys: String, CodingKey {
        case id, classID, courseID, originID, roomID, classStart
        case prepStart, ready, leftHome, entrance, seated, plannedLeave, note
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
    var travelSeconds: Double? { Self.duration(leftHome, seated) }
    var entranceToSeatSeconds: Double? { Self.duration(entrance, seated) }

    /// Minutes between the seat target and the actual seat time. Positive = later than the target.
    func minutesLate(bufferMinutes: Int) -> Double? {
        guard let seated, let classStart else { return nil }
        let target = classStart.addingTimeInterval(-Double(bufferMinutes) * 60)
        return seated.timeIntervalSince(target) / 60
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
    }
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
    /// Version 1 data, migrated into `courses` and `settings` on load.
    var nextClass: ClassPlan?

    enum CodingKeys: String, CodingKey {
        case version, rooms, origins, currentOriginID, courses, settings
        case sessions, activeSessionID, skippedDays, skippedClasses, nextClass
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
        nextClass = try c.decodeIfPresent(ClassPlan.self, forKey: .nextClass)
    }
}
