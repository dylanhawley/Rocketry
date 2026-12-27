//
//  FlightPath+Launch.swift
//  Rocketry
//

import CoreLocation

/// The launch sites whose rockets are known to fly in certain directions.
enum LaunchSite: Sendable {
    case florida, vandenberg, starbase

    init?(_ coordinate: CLLocationCoordinate2D) {
        func isNear(_ latitude: Double, _ longitude: Double) -> Bool {
            CLLocation(latitude: latitude, longitude: longitude)
                .distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)) < 60_000
        }
        if isNear(28.55, -80.6) {
            self = .florida
        } else if isNear(34.7, -120.6) {
            self = .vandenberg
        } else if isNear(26, -97.16) {
            self = .starbase
        } else {
            return nil
        }
    }

    /// Where boosters land that return, when the launch service does not name the place.
    var landingZone: (name: String, coordinate: CLLocationCoordinate2D)? {
        switch self {
        case .florida: ("LZ-40", CLLocationCoordinate2D(latitude: 28.563438, longitude: -80.575262))
        case .vandenberg: ("LZ-4", CLLocationCoordinate2D(latitude: 34.632994, longitude: -120.615193))
        case .starbase: nil
        }
    }
}

extension FlightPath {
    /// The paths a launch could take, most likely first. There is none if its direction is not known.
    ///
    /// Some Starlink launches from Florida fly either southeast or northeast, and which one is not announced
    /// in the launch data. Those have two.
    static func paths(for launch: Launch, details: LaunchDetailed? = nil) -> [FlightPath] {
        let boosters = BoosterReturn.boosters(of: launch, details: details)
        let profile = FlightProfile.profile(vehicle: launch.vehicle, orbit: launch.orbit, boosters: boosters)
        return headings(vehicle: launch.vehicle, mission: launch.mission, details: launch.details,
                        orbit: launch.orbit, pad: launch.location.coordinate)
            .map { FlightPath(pad: launch.location.coordinate, heading: $0, profile: profile, boosters: boosters) }
    }

    /// The directions a launch could fly in, in degrees from north.
    static func headings(
        vehicle: String, mission: String, details: String, orbit: String, pad: CLLocationCoordinate2D
    ) -> [Double] {
        guard let site = LaunchSite(pad) else { return [] }
        if site == .starbase { return vehicle.contains("Starship") ? [97] : [] }
        guard let inclination = inclination(mission: mission, details: details, orbit: orbit, site: site) else { return [] }

        let north = heading(inclination: inclination, latitude: pad.latitude)
        let south = 180 - north
        switch site {
        case .vandenberg:
            // There is land to the north and east.
            return [south]
        case .florida, .starbase:
            // Rockets to the poles turn after they pass Florida's coast, which a straight path can't show.
            if inclination > 60 { return [] }
            return abs(inclination - 43) < 0.5 ? [south, north] : [north]
        }
    }

    /// The northward direction that leads to an orbit, allowing for the speed the Earth's rotation gives.
    static func heading(inclination: Double, latitude: Double) -> Double {
        let radians = Double.pi / 180
        let orbital = asin(min(cos(inclination * radians) / cos(latitude * radians), 1))
        let speed = 7800.0
        return atan2(speed * sin(orbital) - 465 * cos(latitude * radians), speed * cos(orbital)) / radians
    }

    /// The tilt of the orbit against the equator in degrees, for missions known to go to a certain one.
    static func inclination(mission: String, details: String, orbit: String, site: LaunchSite) -> Double? {
        if let match = mission.firstMatch(of: /Starlink Group (\d+)-/), let group = Int(match.1) {
            return starlinkInclinations[group]
        }
        func mentions(_ words: String...) -> Bool { words.contains { mission.localizedStandardContains($0) } }

        if mission.contains(/^(Crew-\d|CRS-|Cygnus|Starliner)/) || mission.contains(/^Dragon CRS/)
            || details.localizedStandardContains("to the International Space Station") {
            return 51.6
        }
        if mentions("Amazon Leo", "Kuiper") { return 51.9 }
        if mentions("GPS III") { return 55 }
        if mentions("BlueBird"), site == .florida { return 53 }
        if orbit == "SSO" || mentions("Transporter-") { return 97.6 }
        // Due east gives the most speed, and high orbits need it.
        if site == .florida, orbit == "GTO" || orbit == "GEO" { return 28.5 }
        return nil
    }

    private static let starlinkInclinations: [Int: Double] = [
        4: 53.2, 5: 43, 6: 43, 7: 53, 8: 53, 9: 53, 10: 53.16, 11: 53, 12: 43, 15: 70, 17: 97.6
    ]
}

extension FlightProfile {
    static func profile(vehicle: String, orbit: String, boosters: [BoosterReturn]) -> FlightProfile {
        if vehicle.contains("Starship") { return .starship }
        if vehicle.contains("Falcon Heavy") { return .heavy }
        guard vehicle.contains("Falcon 9") else { return .other }
        if boosters.contains(where: \.isOnGround) { return .siteLanding }
        return orbit == "GTO" || orbit == "GEO" ? .highOrbit : .shipLanding
    }
}

extension BoosterReturn {
    /// The boosters that are planned to land and whose way back can be drawn.
    static func boosters(of launch: Launch, details: LaunchDetailed?) -> [BoosterReturn] {
        guard ["Falcon 9", "Falcon Heavy", "Starship"].contains(where: launch.vehicle.contains) else { return [] }
        let site = LaunchSite(launch.location.coordinate)
        let landings = details?.boosterLandings ?? []

        let boosters: [BoosterReturn] = landings.compactMap { landing in
            guard landing.attempt != false else { return nil }
            let name = landing.landing_location?.abbrev
            switch landing.type?.abbrev {
            case "ASDS":
                // The core of a Falcon Heavy flies farther than the side boosters that its profile describes.
                guard !launch.vehicle.contains("Falcon Heavy") else { return nil }
                return BoosterReturn(name: name, site: .ship(distance: landing.downrange_distance.map { $0 * 1000 }))
            case "RTLS":
                if let latitude = landing.landing_location?.latitude, let longitude = landing.landing_location?.longitude {
                    return BoosterReturn(name: name, site: .ground(.init(latitude: latitude, longitude: longitude)))
                }
                return site?.landingZone.map { BoosterReturn(name: $0.name, site: .ground($0.coordinate)) }
            default:
                return nil
            }
        }
        // A list without landings can come from a server that does not pass them on yet.
        if landings.isEmpty, launch.boosterReturns == true, let zone = site?.landingZone {
            return [BoosterReturn(name: zone.name, site: .ground(zone.coordinate))]
        }
        return boosters
    }
}
