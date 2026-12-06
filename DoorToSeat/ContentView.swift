//
//  ContentView.swift
//  DoorToSeat
//

import SwiftUI

struct ContentView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            if store.isSampleMode {
                Text("Sample mode — demo data, not real records")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(.orange.opacity(0.9))
                    .foregroundStyle(.white)
            }
            TabView {
                TodayView()
                    .tabItem { Label("Today", systemImage: "sun.horizon") }
                TimetableView()
                    .tabItem { Label("Timetable", systemImage: "calendar") }
                RecordsView()
                    .tabItem { Label("Records", systemImage: "list.bullet.rectangle") }
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape") }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.finishStaleTrips()
                store.fillWalkingData()
                TripTracker.shared.startIfNeeded()
                store.rescheduleNotifications()
            }
        }
    }
}

#Preview("Sample data") {
    ContentView().environment(AppStore(previewSample: true))
}

#Preview("Empty") {
    ContentView().environment(AppStore())
}
