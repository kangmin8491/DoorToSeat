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
