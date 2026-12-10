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
        LegacyRegionMonitor.shared.sync()
    }

    /// Call after a place or building location changes.
    func refresh() {
        Task { await sync() }
        LegacyRegionMonitor.shared.sync()
    }

    private var lastCount: Int?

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
            } catch {}
            // The event stream ended (an error): listen again shortly. The classic monitor covers the gap.
            listening = false
            try? await Task.sleep(for: .seconds(30))
            await setUp()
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
        if count != lastCount {
            lastCount = count
            AppStore.shared.log("Watching \(count) places")
        }
    }
}

/// Backup for CLMonitor: classic region monitoring plus significant location changes.
/// iOS relaunches a terminated app for these (the app was not woken for a departure with
/// CLMonitor alone). Both paths report into the same handler, which ignores repeats.
final class LegacyRegionMonitor: NSObject, CLLocationManagerDelegate {
    static let shared = LegacyRegionMonitor()
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
    }

    func sync() {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        let wanted = AppStore.shared.regionConditions()
        for region in manager.monitoredRegions where wanted[region.identifier] == nil {
            manager.stopMonitoring(for: region)
        }
        let existing = Set(manager.monitoredRegions.map(\.identifier))
        for (id, r) in wanted where !existing.contains(id) {
            let region = CLCircularRegion(center: r.center, radius: min(r.radius, manager.maximumRegionMonitoringDistance),
                                          identifier: id)
            region.notifyOnEntry = true
            region.notifyOnExit = true
            manager.startMonitoring(for: region)
        }
        if wanted.isEmpty {
            manager.stopMonitoringSignificantLocationChanges()
        } else {
            manager.startMonitoringSignificantLocationChanges()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        let id = region.identifier
        Task { @MainActor in AppStore.shared.handleRegionEvent(identifier: id, inside: true, at: .now) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        let id = region.identifier
        Task { @MainActor in AppStore.shared.handleRegionEvent(identifier: id, inside: false, at: .now) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {
        guard state != .unknown else { return }
        let id = region.identifier
        let inside = state == .inside
        Task { @MainActor in AppStore.shared.handleRegionEvent(identifier: id, inside: inside, at: .now) }
    }

    /// A significant location change: a chance to close or follow a trip in progress.
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            AppStore.shared.finishStaleTrips()
            TripTracker.shared.startIfNeeded()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        let id = region?.identifier ?? "?"
        Task { @MainActor in AppStore.shared.log("Region watch failed: \(id.prefix(1))") }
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
