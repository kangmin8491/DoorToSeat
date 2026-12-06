import MapKit
import SwiftUI

/// Pick a spot by moving the map under a fixed pin, or by searching a building or address.
struct MapPickerView: View {
    let title: String
    let initial: CLLocationCoordinate2D?
    let onSave: (CLLocationCoordinate2D) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var position: MapCameraPosition
    @State private var center: CLLocationCoordinate2D?
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var searching = false

    init(title: String, initial: CLLocationCoordinate2D?, onSave: @escaping (CLLocationCoordinate2D) -> Void) {
        self.title = title
        self.initial = initial
        self.onSave = onSave
        if let initial {
            _position = State(initialValue: .region(MKCoordinateRegion(center: initial, latitudinalMeters: 500,
                                                                         longitudinalMeters: 500)))
        } else {
            _position = State(initialValue: .userLocation(fallback: .automatic))
        }
        _center = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Map(position: $position) {
                    UserAnnotation()
                }
                .onMapCameraChange(frequency: .continuous) { context in
                    center = context.region.center
                }
                .mapControls {
                    MapUserLocationButton()
                    MapCompass()
                }

                Image(systemName: "mappin")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(.red)
                    .offset(y: -20)
                    .allowsHitTesting(false)
            }
            .safeAreaInset(edge: .top) {
                if !results.isEmpty {
                    List(results, id: \.self) { item in
                        Button {
                            choose(item)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(item.name ?? "Place")
                                if let address = item.placemark.title {
                                    Text(address).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .frame(maxHeight: 260)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text("Move the map so the pin sits on the spot, or search above.")
                    .font(.footnote)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(.thinMaterial)
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search a building or address")
            .onSubmit(of: .search) {
                Task { await search() }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let center { onSave(center) }
                        dismiss()
                    }
                    .disabled(center == nil)
                }
            }
            .onAppear {
                if initial == nil { LocationAuth.shared.request() }
            }
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        searching = true
        defer { searching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let center {
            request.region = MKCoordinateRegion(center: center, latitudinalMeters: 20_000, longitudinalMeters: 20_000)
        }
        let response = try? await MKLocalSearch(request: request).start()
        results = Array((response?.mapItems ?? []).prefix(8))
    }

    private func choose(_ item: MKMapItem) {
        let coordinate = item.placemark.coordinate
        position = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 300, longitudinalMeters: 300))
        center = coordinate
        results = []
    }
}
