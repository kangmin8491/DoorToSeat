import CoreLocation
import SwiftUI

/// What a map picker is setting: a place you leave from, or a class building.
enum LocationTarget: Identifiable, Hashable {
    case origin(UUID)
    case building(String)

    var id: String {
        switch self {
        case .origin(let id): return "o-\(id.uuidString)"
        case .building(let key): return "b-\(key)"
        }
    }
}

extension View {
    /// Presents the map picker for a place or building and saves the chosen spot.
    func locationPicker(_ target: Binding<LocationTarget?>, store: AppStore) -> some View {
        sheet(item: target) { target in
            switch target {
            case .origin(let id):
                let origin = store.data.origins.first { $0.id == id }
                MapPickerView(title: "Where is \(origin?.name ?? "this place")?",
                              initial: origin.flatMap { o in
                                  o.latitude.flatMap { lat in o.longitude.map { CLLocationCoordinate2D(latitude: lat, longitude: $0) } }
                              }) { coordinate in
                    store.setOriginLocation(id, coordinate)
                }
            case .building(let key):
                let group = store.buildingGroups.first { $0.id == key }
                MapPickerView(title: "Where is \(group?.name ?? "this building")?",
                              initial: group?.coordinate) { coordinate in
                    store.setBuildingLocation(key, coordinate)
                }
            }
        }
    }
}
