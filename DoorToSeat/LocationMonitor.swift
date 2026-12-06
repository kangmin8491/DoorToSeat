import CoreLocation
import Foundation
import Observation
import UIKit

/// Watches the places you leave from and your class buildings with iOS region monitoring.
/// Low power, works while the app is closed (iOS relaunches it in the background),
/// and every location stays on this iPhone.
final class LocationMonitor {
    static let shared = LocationMonitor()
    /// Region radius in meters for places you leave from. Smaller regions are less reliable.
    static let radius = 100.0
    /// Larger for class buildings: arrival is confirmed by GPS during the trip, the region is a backup.
    static let buildingRadius = 150.0
    /// GPS arrival: within this many meters of the building pin.
    static let arrivalMeters = 60.0

    private var monitor: CLMonitor?
    private var listening = false

    /// Call at launch so background relaunches for region events are handled.
    func start() {
        Task { await setUp() }
    }

    /// Call after a place or building location changes.
    func refresh() {
        Task { await sync() }
    }

    private func setUp() async {
        if monitor == nil {
            monitor = await CLMonitor("DoorToSeatPlaces")
        }
        await sync()
        guard !listening, let monitor else { return }
        listening = true
        Task {
            do {
                for try await event in await monitor.events {
                    let inside = event.state == .satisfied
                    guard inside || event.state == .unsatisfied else { continue }
                    AppStore.shared.handleRegionEvent(identifier: event.identifier, inside: inside, at: event.date)
                }
            } catch {
                listening = false
            }
        }
    }

    private func sync() async {
        guard let monitor else { return }
        let wanted = AppStore.shared.regionConditions()
        let existing = await monitor.identifiers
        for id in existing where wanted[id] == nil {
            await monitor.remove(id)
        }
        for (id, region) in wanted where !existing.contains(id) {
            let condition = CLMonitor.CircularGeographicCondition(center: region.center, radius: region.radius)
            await monitor.add(condition, identifier: id, assuming: .unsatisfied)
        }
        let count = await monitor.identifiers.count
        AppStore.shared.log("Watching \(count) places")
    }
}

/// Location permission. Automatic tracking needs "Always".
@Observable
final class LocationAuth: NSObject, CLLocationManagerDelegate {
    static let shared = LocationAuth()

    private let manager = CLLocationManager()
    private(set) var status: CLAuthorizationStatus

    override init() {
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
    }

    var isAlways: Bool { status == .authorizedAlways }

    var statusText: String {
        switch status {
        case .authorizedAlways: return "Always — automatic tracking works"
        case .authorizedWhenInUse: return "While using the app — switch to Always for automatic tracking"
        case .denied, .restricted: return "Off — turn on in Settings"
        default: return "Not asked yet"
        }
    }

    /// Asks for While Using first (iOS requires it), then for Always.
    func request() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: manager.requestAlwaysAuthorization()
        case .denied, .restricted: openSettings()
        default: break
        }
    }

    func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let newStatus = manager.authorizationStatus
        Task { @MainActor in
            self.status = newStatus
            if newStatus == .authorizedWhenInUse {
                self.manager.requestAlwaysAuthorization()
            }
            if newStatus == .authorizedAlways {
                LocationMonitor.shared.refresh()
            }
        }
    }
}


/// While a trip is in progress, follows GPS until the student is near a class building.
/// Runs only between leaving and arriving (usually 10–40 minutes), so battery use stays small.
/// Needs the Background Modes → Location updates capability to keep running with the screen off.
final class TripTracker {
    static let shared = TripTracker()

    private var task: Task<Void, Never>?
    private var background: CLBackgroundActivitySession?

    /// Starts following the trip if one is waiting for its arrival.
    func startIfNeeded() {
        guard task == nil, let trip = AppStore.shared.tripAwaitingArrival, let left = trip.leftHome else { return }
        background = CLBackgroundActivitySession()
        AppStore.shared.log("GPS on for this trip")
        let deadline = left.addingTimeInterval(2 * 3600)
        task = Task {
            do {
                for try await update in CLLocationUpdate.liveUpdates(.fitness) {
                    if Task.isCancelled || Date() > deadline || AppStore.shared.tripAwaitingArrival == nil { break }
                    guard let location = update.location, location.horizontalAccuracy >= 0,
                          location.horizontalAccuracy <= 50 else { continue }
                    if let roomID = AppStore.shared.building(near: location.coordinate,
                                                             within: LocationMonitor.arrivalMeters) {
                        AppStore.shared.arrivedByGPS(roomID: roomID, at: location.timestamp)
                        break
                    }
                }
            } catch {}
            self.finish()
        }
    }

    private func finish() {
        background?.invalidate()
        background = nil
        task = nil
        AppStore.shared.log("GPS off")
    }
}
