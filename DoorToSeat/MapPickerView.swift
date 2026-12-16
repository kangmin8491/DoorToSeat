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
    @State private var satellite = false
    @State private var message: String?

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
                .mapStyle(satellite ? MapStyle.hybrid : MapStyle.standard)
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
                                if let address = item.address?.shortAddress ?? item.address?.fullAddress {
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
                VStack(spacing: 10) {
                    Picker("Map style", selection: $satellite) {
                        Text("Map").tag(false)
                        Text("Satellite").tag(true)
                    }
                    .pickerStyle(.segmented)
                    HStack(alignment: .center, spacing: 12) {
                        Text(message ?? "Move the map so the pin sits on the spot. Building not found? Paste a Google Maps link.")
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        PasteButton(payloadType: String.self) { strings in
                            let text = strings.first ?? ""
                            Task { @MainActor in await useLink(text) }
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.capsule)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(.thinMaterial)
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search, or paste a map link")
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
        if CoordinateParser.containsLink(text) || CoordinateParser.coordinate(in: text) != nil {
            await useLink(text)
            return
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let center {
            request.region = MKCoordinateRegion(center: center, latitudinalMeters: 20_000, longitudinalMeters: 20_000)
        }
        let response = try? await MKLocalSearch(request: request).start()
        results = Array((response?.mapItems ?? []).prefix(8))
    }

    /// Moves the pin to a pasted map link or typed coordinates.
    private func useLink(_ text: String) async {
        message = "Reading the link…"
        if let coordinate = await CoordinateParser.resolve(text) {
            move(to: coordinate)
            message = "Pin moved to the link's spot. Check it on Satellite, then Save."
        } else {
            message = "Couldn't find a location in that. In Google Maps tap Share → Copy link, then paste."
        }
    }

    private func move(to coordinate: CLLocationCoordinate2D) {
        position = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 300, longitudinalMeters: 300))
        center = coordinate
        results = []
        query = ""
    }

    private func choose(_ item: MKMapItem) {
        let coordinate = item.location.coordinate
        position = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 300, longitudinalMeters: 300))
        center = coordinate
        results = []
    }
}
