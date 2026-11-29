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
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
        }
    }
}
