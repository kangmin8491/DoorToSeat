import Foundation
import UserNotifications

/// When this test build stops opening. Apps installed from Xcode with a free Apple account
/// carry a provisioning profile that expires after about a week; after that iOS won't launch
/// the app, not even in the background, so automatic tracking stops silently.
enum AppExpiry {
    static let date: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        guard let start = text.range(of: "<?xml"), let end = text.range(of: "</plist>") else { return nil }
        let xml = Data(String(text[start.lowerBound..<end.upperBound]).utf8)
        let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any]
        return plist?["ExpirationDate"] as? Date
    }()

    /// Days left before the build stops opening (nil for App Store or TestFlight builds).
    static func daysLeft(now: Date = .now) -> Double? {
        date.map { $0.timeIntervalSince(now) / 86_400 }
    }

    /// True when the student should reinstall soon (less than two days left).
    static func isSoon(now: Date = .now) -> Bool {
        (daysLeft(now: now) ?? .infinity) < 2
    }

    /// A reminder the evening before the build expires.
    static func scheduleReminder() {
        guard let date else { return }
        let center = UNUserNotificationCenter.current()
        let id = "dts.expiry"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let at = date.addingTimeInterval(-24 * 3600)
        guard at > .now else { return }
        let content = UNMutableNotificationContent()
        content.title = "DoorToSeat stops tomorrow"
        content.body = "This test build expires \(Fmt.clock(date, sameDayAs: .now)) tomorrow. Reinstall it from Xcode so tracking keeps running."
        content.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
