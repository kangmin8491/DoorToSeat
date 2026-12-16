import CoreLocation
import Foundation

/// How long one segment is expected to take, and where that number came from.
struct Estimate {
    enum Source {
        /// From the student's own trips: how many exist and how many recent ones were used.
        case records(count: Int, used: Int)
        /// Walking distance on the map (no trips yet).
        case map(meters: Double)
        /// The student's own first guess.
        case guess
    }

    var minutes: Int
    var source: Source
    /// Which trips were used, e.g. "this room".
    var scope: String
    var mode: PlanMode

    var usesRecords: Bool {
        if case .records = source { return true }
        return false
    }

    var basis: String {
        switch source {
        case .records(_, let used):
            if used >= Planner.minRecords {
                let stat = mode == .safe ? "slower days" : "median"
                return "\(stat) of last \(used) · \(scope)"
            }
            return used == 1 ? "your 1 trip · \(scope)" : "your \(used) trips · \(scope)"
        case .map(let meters):
            return String(format: "map estimate · %.1f km walk", meters / 1000)
        case .guess:
            return "your estimate"
        }
    }
}

/// The timeline for one commute, counted backwards from the class start.
struct DayPlan {
    let classStart: Date
    let arriveBy: Date
    let leave: Date
    let ready: Date
    let prepStart: Date
    let bufferMinutes: Int
    let prep: Estimate
    let door: Estimate
    let travel: Estimate
    /// The quickest this route has been done (rushed trips), or a 15% faster guess.
    let fastestTravelMinutes: Int

    /// What pace is needed when leaving at `time`.
    func advice(leavingAt time: Date) -> EffortAdvice {
        EffortAdvice.make(available: arriveBy.timeIntervalSince(time) / 60,
                          toClass: classStart.timeIntervalSince(time) / 60,
                          usual: travel.minutes, fastest: fastestTravelMinutes)
    }
}

/// The pace to walk, given when the student actually left.
struct EffortAdvice {
    enum Level { case relaxed, normal, brisk, hurry, late }

    let level: Level
    let message: String

    var symbol: String {
        switch level {
        case .relaxed: return "tortoise"
        case .normal: return "figure.walk"
        case .brisk: return "figure.walk.motion"
        case .hurry: return "hare"
        case .late: return "exclamationmark.triangle"
        }
    }

    /// `available`: minutes until the arrival target; `toClass`: minutes until class starts.
    static func make(available: Double, toClass: Double, usual: Int, fastest: Int) -> EffortAdvice {
        let u = Double(usual)
        if available >= u + 3 {
            return EffortAdvice(level: .relaxed, message: "\(Int(available - u)) min to spare — take it easy.")
        }
        if available >= u {
            return EffortAdvice(level: .normal, message: "Your usual pace gets you there on time.")
        }
        if available >= Double(fastest), available > 0 {
            let percent = Int(((u / available) - 1) * 100 + 0.5)
            if percent <= 15 {
                return EffortAdvice(level: .brisk, message: "Walk briskly — about \(percent)% faster than usual.")
            }
            return EffortAdvice(level: .hurry, message: "Hurry — about \(percent)% faster than usual. Your fastest is \(fastest) min.")
        }
        let late = max(1, Int((Double(fastest) - available).rounded(.up)))
        if Double(fastest) <= toClass {
            // Past the student's own target, but still at the building before class starts.
            return EffortAdvice(level: .hurry, message: "Hurry — you'll reach the building about \(late) min after your target, still before class starts.")
        }
        let classLate = max(1, Int((Double(fastest) - toClass).rounded(.up)))
        return EffortAdvice(level: .late, message: "Even hurrying you'll reach the building about \(classLate) min after class starts.")
    }
}

enum Planner {
    /// From this many trips on, a statistic (median / 80th percentile) is used.
    static let minRecords = 3
    static let window = 7
    /// Trips count as "similar class time" when the class starts within this many minutes.
    static let similarTimeMinutes = 90
    /// Walking speed for map estimates (about 4.8 km/h) and detour factor for straight-line distance.
    static let walkingMetersPerMinute = 80.0
    static let detourFactor = 1.3

    /// Arrive by   = class start − buffer (reaching the class building)
    /// Leave       = arrive by − door-to-building time (from this place, to this room)
    /// Ready       = leave − ready-to-door time
    /// Prep start  = ready − getting-ready time
    static func plan(classStart: Date, roomID: UUID, originID: UUID?, settings: PlanSettings,
                     sessions allSessions: [CommuteSession], rooms: [Room], origins: [Origin],
                     courses: [Course]) -> DayPlan {
        let sessions = planningSessions(allSessions, courses: courses)
        let mode = settings.mode
        let travel = travelEstimate(classStart: classStart, roomID: roomID, originID: originID,
                                    settings: settings, sessions: sessions, rooms: rooms, origins: origins)
        let door = estimate(samples(sessions, \.doorSeconds), initial: settings.initialDoorMinutes,
                            mode: mode, scope: "all mornings")
        let prep = estimate(samples(sessions, \.prepSeconds), initial: settings.initialPrepMinutes,
                            mode: mode, scope: "all mornings")

        let arriveBy = classStart.addingTimeInterval(-Double(settings.seatBufferMinutes) * 60)
        let leave = arriveBy.addingTimeInterval(-Double(travel.minutes) * 60)
        let ready = leave.addingTimeInterval(-Double(door.minutes) * 60)
        let prepStart = ready.addingTimeInterval(-Double(prep.minutes) * 60)

        let rushed = sessions.filter { $0.isWalk && $0.effort == .rushed && $0.originID == originID && $0.roomID == roomID }
            .compactMap(\.travelSeconds)
        let fastest = rushed.min().map { Int(($0 / 60).rounded(.up)) }
            ?? max(1, Int((Double(travel.minutes) * 0.85).rounded()))

        return DayPlan(classStart: classStart, arriveBy: arriveBy, leave: leave, ready: ready,
                       prepStart: prepStart, bufferMinutes: settings.seatBufferMinutes,
                       prep: prep, door: door, travel: travel, fastestTravelMinutes: min(fastest, travel.minutes))
    }

    /// The longest a trip with no class can take and still count as a walk to a building.
    static let maxTripMinutes = 60

    /// Trips that tell how long getting to class takes. A trip made for a class always counts.
    /// A trip with no class counts only when it left within the hours of the timetable
    /// (from 2 hours before the earliest class to the latest class start) and took at most an hour:
    /// a walk at midnight that happens to pass a campus building is not a commute.
    static func planningSessions(_ sessions: [CommuteSession], courses: [Course]) -> [CommuteSession] {
        let starts = courses.filter(\.plansCommute).map(\.startMinute)
        guard let earliest = starts.min(), let latest = starts.max() else { return sessions }
        return sessions.filter { s in
            if s.classStart != nil || s.courseID != nil { return true }
            guard let left = s.leftHome else { return true }
            let minute = Fmt.minute(of: left)
            guard minute >= earliest - 120, minute <= latest else { return false }
            if let travel = s.travelSeconds, travel > Double(maxTripMinutes) * 60 { return false }
            return true
        }
    }

    /// Door-to-building time from this place to this room:
    /// 1. the most specific set of the student's trips with at least 3 records —
    ///    this room at a similar class time, then this room, then the same building;
    /// 2. otherwise the set with the most trips (even a single trip counts right away);
    /// 3. otherwise the walking distance on the map;
    /// 4. otherwise the student's own estimate.
    static func travelEstimate(classStart: Date, roomID: UUID, originID: UUID?, settings: PlanSettings,
                               sessions: [CommuteSession], rooms: [Room], origins: [Origin]) -> Estimate {
        // Compare building names without spaces: OCR may read "1호관" as "1 호관".
        func key(_ s: String) -> String { s.filter { !$0.isWhitespace }.lowercased() }
        let target = Fmt.minute(of: classStart)
        let room = rooms.first { $0.id == roomID }
        let building = key(room?.building ?? "")
        // Bus or car rides don't tell how long the walk takes.
        let fromHere = sessions.filter { $0.travelSeconds != nil && $0.originID == originID && $0.isWalk }
        let sameRoom = fromHere.filter { $0.roomID == roomID }
        let similarTime = sameRoom.filter { s in
            guard let start = s.classStart else { return false }
            return abs(Fmt.minute(of: start) - target) <= similarTimeMinutes
        }
        let sameBuilding: [CommuteSession] = building.isEmpty ? [] : fromHere.filter { s in
            key(rooms.first { $0.id == s.roomID }?.building ?? "") == building
        }

        let levels: [([CommuteSession], String)] = [
            (similarTime, "this room, similar class time"),
            (sameRoom, "this room"),
            (sameBuilding, "same building"),
        ]
        let chosen = levels.first(where: { $0.0.count >= minRecords })
            ?? levels.filter { !$0.0.isEmpty }.max(by: { $0.0.count < $1.0.count })
        if let chosen {
            // Rushed or relaxed trips are converted to normal pace first.
            return estimate(samples(chosen.0, \.normalizedTravelSeconds), initial: settings.initialTravelMinutes,
                            mode: settings.mode, scope: chosen.1)
        }

        if let meters = distance(from: origins.first { $0.id == originID }, to: room) {
            let walk = Int((meters * detourFactor / walkingMetersPerMinute).rounded(.up))
            return Estimate(minutes: walk, source: .map(meters: meters),
                            scope: "", mode: settings.mode)
        }
        return Estimate(minutes: settings.initialTravelMinutes, source: .guess, scope: "", mode: settings.mode)
    }

    static func distance(from origin: Origin?, to room: Room?) -> Double? {
        guard let oLat = origin?.latitude, let oLon = origin?.longitude,
              let rLat = room?.latitude, let rLon = room?.longitude else { return nil }
        return CLLocation(latitude: oLat, longitude: oLon).distance(from: CLLocation(latitude: rLat, longitude: rLon))
    }

    static func samples(_ sessions: [CommuteSession],
                        _ value: KeyPath<CommuteSession, Double?>) -> [(date: Date, seconds: Double)] {
        sessions.compactMap { s in
            s[keyPath: value].map { (date: s.referenceDate, seconds: $0) }
        }
    }

    /// No trips: the student's own estimate. Otherwise the most recent 7 trips —
    /// median (Usual) or 80th percentile (Safe), rounded up to whole minutes.
    static func estimate(_ samples: [(date: Date, seconds: Double)], initial: Int,
                         mode: PlanMode, scope: String) -> Estimate {
        guard !samples.isEmpty else {
            return Estimate(minutes: initial, source: .guess, scope: scope, mode: mode)
        }
        let recent = samples.sorted { $0.date > $1.date }.prefix(window).map { $0.seconds.rounded() }.sorted()
        let value = statistic(recent, mode: mode)
        return Estimate(minutes: Int((value / 60).rounded(.up)),
                        source: .records(count: samples.count, used: recent.count),
                        scope: scope, mode: mode)
    }

    /// `sorted` must be ascending and non-empty.
    static func statistic(_ sorted: [Double], mode: PlanMode) -> Double {
        switch mode {
        case .usual:
            let mid = sorted.count / 2
            return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
        case .safe:
            let rank = Int((0.8 * Double(sorted.count)).rounded(.up))
            return sorted[max(0, min(sorted.count - 1, rank - 1))]
        }
    }
}
