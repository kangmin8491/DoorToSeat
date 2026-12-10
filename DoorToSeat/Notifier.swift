import Foundation
import UserNotifications

/// Schedules local notifications for getting ready and leaving. No server needed.
enum Notifier {
    struct Entry {
        let key: String
        let title: String
        let plan: DayPlan
        let roomName: String
        let done: Set<Step>
    }

    static let prefix = "dts.c."
    static let testID = "dts.test"
    /// The last reschedule. Each one waits for the previous to finish, so an older set of
    /// reminders can never be added after a newer one removed it (e.g. a skipped day).
    private static var lastReschedule: Task<Void, Never>?

    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Replaces all commute reminders with reminders for `entries`.
    /// Only future, not-yet-done steps are scheduled.
    static func reschedule(_ entries: [Entry]) {
        let now = Date()
        var requests: [UNNotificationRequest?] = []
        for e in entries {
            let plan = e.plan
            let seat = Fmt.clock(plan.seatTarget)
            let start = Fmt.clock(plan.classStart)
            if e.done.isDisjoint(with: [.prepStart, .ready, .leftHome]) {
                requests.append(request("\(prefix)\(e.key).prep", at: plan.prepStart, now: now,
                                        title: "Start getting ready",
                                        body: "\(e.title) at \(start). Be ready by \(Fmt.clock(plan.ready)) to leave at \(Fmt.clock(plan.leave))."))
            }
            if plan.ready != plan.leave, e.done.isDisjoint(with: [.ready, .leftHome]) {
                requests.append(request("\(prefix)\(e.key).ready", at: plan.ready, now: now,
                                        title: "Finish getting ready",
                                        body: "Leave home at \(Fmt.clock(plan.leave))."))
            }
            if !e.done.contains(.leftHome) {
                requests.append(request("\(prefix)\(e.key).leave", at: plan.leave, now: now,
                                        title: "Time to leave",
                                        body: "Leave now to be seated in \(e.roomName) by \(seat). \(e.title) starts at \(start)."))
            }
        }
        let scheduled = requests.compactMap { $0 }
        let center = UNUserNotificationCenter.current()
        let previous = lastReschedule
        lastReschedule = Task {
            await previous?.value
            let pending = await center.pendingNotificationRequests()
            let old = pending.map(\.identifier).filter { $0.hasPrefix(prefix) || ["dts.prepStart", "dts.ready", "dts.leave"].contains($0) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            for r in scheduled {
                try? await center.add(r)
            }
        }
    }

    private static func request(_ id: String, at date: Date, now: Date, title: String, body: String) -> UNNotificationRequest? {
        guard date > now else { return nil }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return UNNotificationRequest(identifier: id, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
    }

    /// Shows a notification right away (e.g. the pace advice when leaving).
    static func notifyNow(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: id, content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }

    /// For the at-home test: a notification one minute from now.
    static func scheduleTest() {
        let content = UNMutableNotificationContent()
        content.title = "DoorToSeat test"
        content.body = "Notifications work. Lock your iPhone next time to check the lock screen."
        content.sound = .default
        let request = UNNotificationRequest(identifier: testID, content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: false))
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }
}

/// Shows notifications as banners even while the app is open.
nonisolated final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = NotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
