import CoreMotion
import Foundation

/// Reads walking (steps and distance) that the iPhone already measures, for any time
/// in the last 7 days. Nothing leaves the phone.
nonisolated enum Walking {
    nonisolated(unsafe) static let pedometer = CMPedometer()
    nonisolated(unsafe) static let activity = CMMotionActivityManager()

    static var isAvailable: Bool {
        CMPedometer.isStepCountingAvailable() && CMPedometer.isDistanceAvailable()
    }

    static var isAuthorized: Bool {
        CMPedometer.authorizationStatus() == .authorized
    }

    static var isDenied: Bool {
        let status = CMPedometer.authorizationStatus()
        return status == .denied || status == .restricted
    }

    /// Minutes the iPhone spent in a vehicle (bus, car) between two times, or nil if unknown.
    static func vehicleMinutes(from start: Date, to end: Date) async -> Double? {
        guard CMMotionActivityManager.isActivityAvailable(), end > start else { return nil }
        let activities: [CMMotionActivity]? = await withCheckedContinuation { continuation in
            activity.queryActivityStarting(from: start, to: end, to: OperationQueue()) { list, error in
                continuation.resume(returning: error == nil ? list : nil)
            }
        }
        guard let activities else { return nil }
        let sorted = activities.sorted { $0.startDate < $1.startDate }
        var seconds = 0.0
        for (i, a) in sorted.enumerated() where a.automotive && a.confidence != .low {
            let from = max(a.startDate, start)
            let to = i + 1 < sorted.count ? min(sorted[i + 1].startDate, end) : end
            seconds += max(0, to.timeIntervalSince(from))
        }
        return seconds / 60
    }

    /// When the walk out of home began, for a region exit reported at `exit`: the start of the
    /// last walking stretch in the 15 minutes before it. Short stops (up to 2 minutes, a red
    /// light or the elevator) stay part of the walk; waiting at a bus stop afterwards does not
    /// move the start. nil if the motion history has no walking there.
    static func departureStart(before exit: Date) async -> Date? {
        guard CMMotionActivityManager.isActivityAvailable() else { return nil }
        let from = exit.addingTimeInterval(-15 * 60)
        let activities: [CMMotionActivity]? = await withCheckedContinuation { continuation in
            activity.queryActivityStarting(from: from, to: exit, to: OperationQueue()) { list, error in
                continuation.resume(returning: error == nil ? list : nil)
            }
        }
        guard let activities, !activities.isEmpty else { return nil }
        let sorted = activities.sorted { $0.startDate < $1.startDate }
        // Each activity lasts until the next one starts.
        let spans: [(start: Date, end: Date, moving: Bool)] = sorted.enumerated().map { i, a in
            let end = i + 1 < sorted.count ? sorted[i + 1].startDate : exit
            return (max(a.startDate, from), min(end, exit), (a.walking || a.running) && a.confidence != .low)
        }
        guard let last = spans.lastIndex(where: { $0.moving && $0.end.timeIntervalSince($0.start) >= 20 }) else {
            return nil
        }
        var start = spans[last].start
        var i = last - 1
        while i >= 0 {
            let span = spans[i]
            if span.moving {
                start = span.start
            } else if span.end.timeIntervalSince(span.start) > 120 {
                break
            }
            i -= 1
        }
        return start
    }

    /// Steps and meters walked between two times, or nil if not available.
    /// The first call asks for Motion & Fitness permission.
    static func query(from start: Date, to end: Date) async -> (steps: Int, meters: Double)? {
        guard isAvailable, end > start else { return nil }
        return await withCheckedContinuation { continuation in
            pedometer.queryPedometerData(from: start, to: end) { data, error in
                guard let data, error == nil else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: (data.numberOfSteps.intValue, data.distance?.doubleValue ?? 0))
            }
        }
    }
}
