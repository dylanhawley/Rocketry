//
//  SpotListView.swift
//  Rocketry
//

import MapKit
import SwiftUI

/// The best places to watch a launch from, on the launch's page. It is empty where no spots are known.
struct SpotListCard: View {
    let launch: Launch

    var body: some View {
        let spots = ViewingSpot.spots(for: launch)
        if !spots.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Label("Where to Watch".uppercased(), systemImage: "binoculars.fill")
                    .font(Font.system(size: 12))
                    .foregroundStyle(.white.opacity(0.75))
                    .fontWeight(.semibold)
                    .labelStyle(CustomLabel(spacing: 4))
                    .accessibilityAddTraits(.isHeader)
                ForEach(spots.prefix(3)) { spot in
                    SpotRow(launch: launch, spot: spot)
                    Divider()
                }
                NavigationLink {
                    SpotListView(launch: launch)
                } label: {
                    HStack {
                        Text("All spots on a map")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .imageScale(.small)
                            .accessibilityHidden(true)
                    }
                    .fontWeight(.medium)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .infoCard()
        }
    }
}

/// All viewing spots for a launch, on a map and in a list.
struct SpotListView: View {
    let launch: Launch
    @State private var order = Order.best
    @State private var position: MapCameraPosition
    /// The spot whose pin was tapped.
    @State private var selection: ViewingSpot.ID?

    init(launch: Launch) {
        self.launch = launch
        // Starts close to the launch site. The spots farther away would make the others overlap.
        _position = State(initialValue: .region(MKCoordinateRegion(
            center: launch.location.coordinate, latitudinalMeters: 60_000, longitudinalMeters: 60_000)))
    }

    private enum Order {
        case best, nearest
    }

    /// From farther away, the drive to the launch site matters more than which spot is closest.
    private static let nearbyRange = 300 * ViewingThresholds.metersPerMile

    /// Where the user is, if that is known and near enough to sort by.
    private var viewpoint: Viewpoint? {
        guard let viewpoint = UserLocation.shared.viewpoint,
              viewpoint.distance(to: launch.location.coordinate) <= Self.nearbyRange else { return nil }
        return viewpoint
    }

    private var spots: [ViewingSpot] {
        let spots = ViewingSpot.spots(for: launch)
        guard order == .nearest, let viewpoint else { return spots }
        return spots.sorted { viewpoint.distance(to: $0.coordinate) < viewpoint.distance(to: $1.coordinate) }
    }

    var body: some View {
        VStack(spacing: 0) {
            map
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if viewpoint != nil {
                            Picker("Sort by", selection: $order) {
                                Text("Best view").tag(Order.best)
                                Text("Nearest to you").tag(Order.nearest)
                            }
                            .pickerStyle(.segmented)
                        }
                        ForEach(spots) { spot in
                            SpotRow(launch: launch, spot: spot)
                                .padding(12)
                                .infoCard()
                                .overlay {
                                    if spot.id == selection {
                                        RoundedRectangle(cornerRadius: 16).strokeBorder(.white, lineWidth: 2)
                                    }
                                }
                                .id(spot.id)
                        }
                        Text("Fees and hours were checked in \(ViewingSpot.lastChecked). They can change on launch day.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                }
                .onChange(of: selection) {
                    guard let selection else { return }
                    withAnimation { reader.scrollTo(selection, anchor: .top) }
                }
            }
        }
        .background { SkyView(launch: launch).ignoresSafeArea() }
        .navigationTitle("Where to Watch")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var map: some View {
        Map(position: $position, selection: $selection) {
            ForEach(spots) { spot in
                Marker(spot.name, systemImage: "binoculars.fill", coordinate: spot.coordinate)
                    .tint(.blue)
                    .tag(spot.id)
            }
            Marker(launch.location.name, image: "rocket.fill", coordinate: launch.location.coordinate)
                .tint(.red)
        }
        .mapStyle(.hybrid)
        .frame(height: 280)
    }
}

/// A spot with a small picture of the launch from there, which opens its page.
private struct SpotRow: View {
    let launch: Launch
    let spot: ViewingSpot
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Large text needs the full width.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 14))
        NavigationLink {
            SpotDetailView(launch: launch, spot: spot)
        } label: {
            layout {
                SpotSceneView(launch: launch, details: LaunchDetails.shared[launch], spot: spot, isCompact: true)
                    .frame(width: 112, height: 112)
                    .clipShape(.rect(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(spot.name)
                        .font(.headline)
                    Text("\(spot.distanceText(to: launch)) from the pad")
                        .foregroundStyle(.white.opacity(0.75))
                    Text(spot.fee ?? "Free")
                        .foregroundStyle(spot.isFree ? Color.mint : Color.white.opacity(0.75))
                        .lineLimit(2)
                    if spot.isClosed(for: launch) {
                        Text("Closes at dusk, and this launch is in the dark")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.subheadline)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

extension ViewingSpot {
    /// A spot without a fee costs nothing.
    var isFree: Bool { fee.map { $0.hasPrefix("Free") } ?? true }

    /// How far the launch pad is, such as "12 miles".
    func distanceText(to launch: Launch) -> String {
        Measurement(value: distance(to: launch.location.coordinate), unit: UnitLength.meters).formatted(
            .measurement(width: .wide, usage: .road, numberFormatStyle: .number.precision(.significantDigits(1...2))))
    }

    /// Whether it closes at dusk while the launch is in the dark.
    func isClosed(for launch: Launch) -> Bool {
        closesAtDusk && launch.schedule.hasTime && SolarDay.sunAltitude(at: launch.net, coordinate: coordinate) < -3
    }
}

#if DEBUG
#Preview {
    ModelContainerPreview(PreviewSampleData.inMemoryContainer) {
        NavigationStack {
            ScrollView { SpotListCard(launch: Launch.sampleLaunches[0]).padding() }
        }
        .preferredColorScheme(.dark)
    }
}
#endif
