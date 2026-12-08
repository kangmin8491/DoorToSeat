//
//  DoorToSeatApp.swift
//  DoorToSeat
//

import SwiftUI
import UserNotifications

@main
struct DoorToSeatApp: App {
    @State private var store = AppStore.shared

    init() {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        // Shows in the tracking log when iOS started the app (also when it wakes it for a location event).
        AppStore.shared.log("App started")
        // Start region monitoring right away: iOS may have launched the app for a region event.
        LocationMonitor.shared.start()
        // A trip may be in progress (e.g. the app was relaunched in the background).
        TripTracker.shared.startIfNeeded()
        AppExpiry.scheduleReminder()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
        }
    }
}
