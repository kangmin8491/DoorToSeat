import AppIntents

/// Record the two key moments without opening the app:
/// Siri, the Shortcuts app, Back Tap (Settings → Accessibility → Touch → Back Tap) or the Action Button.
struct RecordLeaveHomeIntent: AppIntent {
    static let title: LocalizedStringResource = "Record Leave home"
    static let description = IntentDescription("Marks the moment you leave home for your next class.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let problem = AppStore.shared.record(.leftHome)
        let text = problem ?? "Left home at \(Fmt.clock(.now))."
        return .result(dialog: "\(text)")
    }
}

struct RecordSeatedIntent: AppIntent {
    static let title: LocalizedStringResource = "Record Seated"
    static let description = IntentDescription("Marks the moment you sit down in class.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let problem = AppStore.shared.record(.seated)
        let text = problem ?? "Seated at \(Fmt.clock(.now))."
        return .result(dialog: "\(text)")
    }
}

struct RecordStartGettingReadyIntent: AppIntent {
    static let title: LocalizedStringResource = "Record Start getting ready"
    static let description = IntentDescription("Marks the moment you start getting ready.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let problem = AppStore.shared.record(.prepStart)
        let text = problem ?? "Started getting ready at \(Fmt.clock(.now))."
        return .result(dialog: "\(text)")
    }
}

struct DoorToSeatShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RecordLeaveHomeIntent(),
                    phrases: ["I'm leaving with \(.applicationName)", "Leave home in \(.applicationName)"],
                    shortTitle: "Leave home",
                    systemImageName: "door.left.hand.open")
        AppShortcut(intent: RecordSeatedIntent(),
                    phrases: ["I'm seated in \(.applicationName)", "Seated in \(.applicationName)"],
                    shortTitle: "Seated",
                    systemImageName: "chair")
        AppShortcut(intent: RecordStartGettingReadyIntent(),
                    phrases: ["Start getting ready in \(.applicationName)"],
                    shortTitle: "Start getting ready",
                    systemImageName: "alarm")
    }
}
