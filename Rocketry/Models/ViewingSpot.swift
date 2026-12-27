//
//  ViewingSpot.swift
//  Rocketry
//

import CoreLocation

/// A public place to watch launches from. The list comes with the app, in ViewingSpots.json.
struct ViewingSpot: Codable, Identifiable, Hashable, Sendable {
    /// What lies between the viewer and the launch pads.
    enum Scene: String, Codable, Sendable {
        case lagoon, beach, bridge, park, pier, marsh, city
    }

    let id: String
    let name: String
    let area: String
    let latitude: Double
    let longitude: Double
    let scene: Scene
    let fee: String?
    let hours: String?
    let summary: String
    let photoTip: String?
    let caution: String?
    /// The pads that can be seen, such as "SLC-40". From other places only the climb is seen.
    let padsInView: [String]
    /// The pads whose launches it is closed for.
    let notForPads: [String]
    let closesAtDusk: Bool
    /// The page of whoever runs the place.
    let link: URL?

    /// When fees, hours and closures were last checked.
    static let lastChecked = "December 2026"

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// In meters.
    func distance(to coordinate: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }

    static let all: [ViewingSpot] = {
        guard let url = Bundle.main.url(forResource: "ViewingSpots", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ViewingSpot].self, from: data)) ?? []
    }()

    /// The spots for a launch, best first: open at that time, then with a view of the pad, then closest.
    static func spots(for launch: Launch, among spots: [ViewingSpot] = all) -> [ViewingSpot] {
        let pad = launch.location.coordinate
        guard LaunchSite(pad) == .florida else { return [] }
        let name = padName(at: pad)
        let isDark = launch.schedule.hasTime && SolarDay.sunAltitude(at: launch.net, coordinate: pad) < -3

        func rank(_ spot: ViewingSpot) -> (Int, Int, Double) {
            (isDark && spot.closesAtDusk ? 1 : 0, name.map(spot.padsInView.contains) == true ? 0 : 1, spot.distance(to: pad))
        }
        return spots
            .filter { spot in name.map(spot.notForPads.contains) != true }
            .map { ($0, rank($0)) }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    /// The short name of the Florida pad at a place. Launch Library's own names vary.
    static func padName(at coordinate: CLLocationCoordinate2D) -> String? {
        let pads = [
            ("LC-39A", 28.6083, -80.6043), ("SLC-40", 28.5619, -80.5774), ("SLC-41", 28.5834, -80.5830),
            ("SLC-37", 28.5317, -80.5650), ("LC-36", 28.4706, -80.5422)
        ]
        let place = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return pads.first { CLLocation(latitude: $0.1, longitude: $0.2).distance(from: place) < 1_000 }?.0
    }
}
