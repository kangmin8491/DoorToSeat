import Foundation

/// How long one segment is expected to take, and where that number came from.
struct Estimate {
    var minutes: Int
    var recordCount: Int
    var usesRecords: Bool
    /// Which records were used, e.g. "this room, similar class time".
    var scope: String
    var mode: PlanMode

    var basis: String {
        if usesRecords {
            let stat = mode == .safe ? "slower days" : "median"
            return "\(stat) of last \(min(recordCount, Planner.window)) · \(scope)"
        }
        if recordCount == 0 {
            return "your estimate · no records yet"
        }
        return "your estimate · \(recordCount) of \(Planner.minRecords) records"
    }
}

/// The timeline for one commute, counted backwards from the class start.
struct DayPlan {
    let classStart: Date
    let seatTarget: Date
    let leave: Date
    let ready: Date
    let prepStart: Date
    let bufferMinutes: Int
    let prep: Estimate
    let door: Estimate
    let travel: Estimate
}

enum Planner {
    static let minRecords = 3
    static let window = 7
    /// Records count as "similar class time" when the class starts within this many minutes.
    static let similarTimeMinutes = 90

    /// Seat target = class start − buffer
    /// Leave       = seat target − door-to-seat time (from this place, to this room)
    /// Ready       = leave − ready-to-door time
    /// Prep start  = ready − getting-ready time
    static func plan(classStart: Date, roomID: UUID, originID: UUID?, settings: PlanSettings,
                     sessions: [CommuteSession], rooms: [Room]) -> DayPlan {
        let mode = settings.mode
        let travel = travelEstimate(classStart: classStart, roomID: roomID, originID: originID,
                                    settings: settings, sessions: sessions, rooms: rooms)
        let door = estimate(samples(sessions, \.doorSeconds), initial: settings.initialDoorMinutes,
                            mode: mode, scope: "all mornings")
        let prep = estimate(samples(sessions, \.prepSeconds), initial: settings.initialPrepMinutes,
                            mode: mode, scope: "all mornings")

        let seatTarget = classStart.addingTimeInterval(-Double(settings.seatBufferMinutes) * 60)
        let leave = seatTarget.addingTimeInterval(-Double(travel.minutes) * 60)
        let ready = leave.addingTimeInterval(-Double(door.minutes) * 60)
        let prepStart = ready.addingTimeInterval(-Double(prep.minutes) * 60)

        return DayPlan(classStart: classStart, seatTarget: seatTarget, leave: leave, ready: ready,
                       prepStart: prepStart, bufferMinutes: settings.seatBufferMinutes,
                       prep: prep, door: door, travel: travel)
    }

    /// Uses the most specific set of records that has at least 3 commutes:
    /// 1. this place → this room, class starting at a similar time
    /// 2. this place → this room
    /// 3. this place → any room in the same building
    /// Otherwise the student's own first estimate.
    static func travelEstimate(classStart: Date, roomID: UUID, originID: UUID?, settings: PlanSettings,
                               sessions: [CommuteSession], rooms: [Room]) -> Estimate {
        let target = Fmt.minute(of: classStart)
        // Compare building names without spaces: OCR may read "1호관" as "1 호관".
        func key(_ s: String) -> String { s.filter { !$0.isWhitespace }.lowercased() }
        let building = key(rooms.first { $0.id == roomID }?.building ?? "")
        let fromHere = sessions.filter { $0.travelSeconds != nil && $0.originID == originID }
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
        if let hit = levels.first(where: { $0.0.count >= minRecords }) {
            return estimate(samples(hit.0, \.travelSeconds), initial: settings.initialTravelMinutes,
                            mode: settings.mode, scope: hit.1)
        }
        return Estimate(minutes: settings.initialTravelMinutes, recordCount: sameRoom.count,
                        usesRecords: false, scope: "", mode: settings.mode)
    }

    static func samples(_ sessions: [CommuteSession],
                        _ value: KeyPath<CommuteSession, Double?>) -> [(date: Date, seconds: Double)] {
        sessions.compactMap { s in
            s[keyPath: value].map { (date: s.referenceDate, seconds: $0) }
        }
    }

    /// Fewer than 3 records: the student's own estimate.
    /// 3 or more: the most recent 7 records — median (Usual) or 80th percentile (Safe),
    /// rounded up to whole minutes.
    static func estimate(_ samples: [(date: Date, seconds: Double)], initial: Int,
                         mode: PlanMode, scope: String) -> Estimate {
        guard samples.count >= minRecords else {
            return Estimate(minutes: initial, recordCount: samples.count, usesRecords: false,
                            scope: scope, mode: mode)
        }
        let recent = samples.sorted { $0.date > $1.date }.prefix(window).map { $0.seconds.rounded() }.sorted()
        let value = statistic(recent, mode: mode)
        return Estimate(minutes: Int((value / 60).rounded(.up)), recordCount: samples.count,
                        usesRecords: true, scope: scope, mode: mode)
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
