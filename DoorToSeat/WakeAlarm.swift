import ActivityKit
import AlarmKit
import Foundation
import Observation
import SwiftUI

struct WakeAlarmMetadata: AlarmMetadata {}

/// A real alarm (it rings through silent mode and Focus, like the Clock app) at the
/// "start getting ready" time of upcoming commutes. The time follows the plan, so it moves
/// by itself as door-to-seat records change.
@Observable
final class WakeAlarm {
    static let shared = WakeAlarm()

    private(set) var authorized = AlarmManager.shared.authorizationState == .authorized
    private(set) var nextAlarm: Date? = UserDefaults.standard.object(forKey: "wakeAlarmNext") as? Date
    private var syncTask: Task<Void, Never>?
    /// Test alarms survive the resync that follows any change.
    private var testIDs: Set<UUID> = []

    var isDenied: Bool { AlarmManager.shared.authorizationState == .denied }

    func requestAuthorization() async -> Bool {
        let state = try? await AlarmManager.shared.requestAuthorization()
        authorized = state == .authorized
        return authorized
    }

    /// Rings once in a minute, to hear what it sounds like.
    func scheduleTest() async -> Bool {
        let alert = AlarmPresentation.Alert(
            title: "DoorToSeat test alarm",
            stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.circle"))
        let attributes = AlarmAttributes<WakeAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert), metadata: WakeAlarmMetadata(), tintColor: .orange)
        let configuration = AlarmManager.AlarmConfiguration<WakeAlarmMetadata>.alarm(
            schedule: .fixed(Date().addingTimeInterval(60)), attributes: attributes)
        let id = UUID()
        testIDs.insert(id)
        return (try? await AlarmManager.shared.schedule(id: id, configuration: configuration)) != nil
    }

    /// Replaces this app's scheduled alarms with one per upcoming commute (at most 3).
    func sync(_ wakeups: [(title: String, at: Date)], enabled: Bool) {
        // The previous sync is cancelled and awaited, so an alarm it was still scheduling
        // can't appear after this sync has cleared the old ones.
        let previous = syncTask
        previous?.cancel()
        syncTask = Task {
            await previous?.value
            if Task.isCancelled { return }
            let manager = AlarmManager.shared
            authorized = manager.authorizationState == .authorized
            for alarm in (try? manager.alarms) ?? [] where alarm.state == .scheduled && !testIDs.contains(alarm.id) {
                try? manager.cancel(id: alarm.id)
            }
            var first: Date?
            if enabled, authorized {
                for wakeup in wakeups.prefix(3) where wakeup.at > Date().addingTimeInterval(60) {
                    if Task.isCancelled { return }
                    let alert = AlarmPresentation.Alert(
                        title: "Time to get ready · \(wakeup.title)",
                        stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.circle"))
                    let attributes = AlarmAttributes<WakeAlarmMetadata>(
                        presentation: AlarmPresentation(alert: alert), metadata: WakeAlarmMetadata(), tintColor: .orange)
                    let configuration = AlarmManager.AlarmConfiguration<WakeAlarmMetadata>.alarm(
                        schedule: .fixed(wakeup.at), attributes: attributes)
                    if (try? await manager.schedule(id: UUID(), configuration: configuration)) != nil,
                       first.map({ wakeup.at < $0 }) ?? true {
                        first = wakeup.at
                    }
                }
            }
            if Task.isCancelled { return }
            nextAlarm = first
            UserDefaults.standard.set(first, forKey: "wakeAlarmNext")
        }
    }
}
