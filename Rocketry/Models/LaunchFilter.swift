//
//  LaunchFilter.swift
//  Rocketry
//

import CoreLocation
import Foundation

/// Which launches the list shows, or which ones the user is reminded of.
struct LaunchFilter: Equatable, Sendable {
    enum Area: String, Codable, CaseIterable, Sendable {
        case nearYou, unitedStates, worldwide, places
    }

    var area = Area.unitedStates
    /// The names of the chosen regions and spaceports, for `Area.places`.
    var places: Set<String> = []
    var onlyGoodToWatch = false

    /// A short name for the area, such as "Near You" or "Florida, New Zealand".
    var areaText: String {
        switch area {
        case .nearYou: "Near You"
        case .unitedStates: "United States"
        case .worldwide: "Worldwide"
        case .places: placesText ?? "No Places"
        }
    }

    /// The chosen places, or `nil` if there are none.
    var placesText: String? {
        switch places.count {
        case 0: nil
        case 1, 2: places.map(LaunchPlace.shortName).sorted().joined(separator: ", ")
        default: "\(places.count) Places"
        }
    }

    var text: String {
        onlyGoodToWatch ? "\(areaText) · Good to Watch" : areaText
    }

    func isRegionChosen(_ region: LaunchPlace.Region) -> Bool {
        places.contains(region.name)
    }

    func isSpaceportChosen(_ spaceport: String, in region: LaunchPlace.Region) -> Bool {
        isRegionChosen(region) || places.contains(spaceport)
    }

    /// Adds or removes a whole region, which includes spaceports that it gets later.
    mutating func toggle(_ region: LaunchPlace.Region) {
        let wasChosen = isRegionChosen(region)
        places.subtract(region.spaceports.map(\.name))
        if wasChosen { places.remove(region.name) } else { places.insert(region.name) }
    }

    /// Adds or removes one spaceport. Without one of its spaceports, a region is no longer chosen as a whole.
    mutating func toggle(_ spaceport: String, in region: LaunchPlace.Region) {
        if places.remove(region.name) != nil {
            places.formUnion(region.spaceports.map(\.name))
        }
        if places.remove(spaceport) == nil { places.insert(spaceport) }
    }
}

/// Lets user defaults store a filter as text.
extension LaunchFilter: RawRepresentable {
    private struct Stored: Codable {
        let area: Area
        let places: [String]
        let onlyGoodToWatch: Bool
    }

    init?(rawValue: String) {
        guard let stored = try? JSONDecoder().decode(Stored.self, from: Data(rawValue.utf8)) else { return nil }
        self.init(area: stored.area, places: Set(stored.places), onlyGoodToWatch: stored.onlyGoodToWatch)
    }

    var rawValue: String {
        let stored = Stored(area: area, places: places.sorted(), onlyGoodToWatch: onlyGoodToWatch)
        let encoder = JSONEncoder()
        // Equal filters need equal text, because Swift compares them by it.
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(stored)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// The rare launches that the user wants to hear about wherever they are, whatever the forecast.
struct SpecialLaunches: Equatable, Sendable {
    var starship = false
    /// Falcon Heavy, when its side boosters land back at the launch site.
    var falconHeavyReturns = false

    var isEmpty: Bool { !starship && !falconHeavyReturns }

    func contains(_ launch: Launch) -> Bool {
        (starship && launch.vehicle.hasPrefix("Starship"))
            || (falconHeavyReturns && launch.vehicle.hasPrefix("Falcon Heavy") && launch.boosterReturns == true)
    }
}

/// Decides whether launches pass a filter, with everything that the answer depends on.
struct LaunchMatcher: Equatable {
    var filter: LaunchFilter
    var thresholds: ViewingThresholds
    /// Where the user is, if known.
    var viewpoint: Viewpoint?

    func matches(_ launch: Launch) -> Bool {
        isInArea(launch) && (!filter.onlyGoodToWatch || isGoodToWatch(launch))
    }

    func isInArea(_ launch: Launch) -> Bool {
        switch filter.area {
        case .worldwide: true
        case .unitedStates: launch.country_code == "USA"
        case .nearYou: viewpoint?.canSee(launch) ?? false
        case .places:
            filter.places.contains(launch.location.locality) || filter.places.contains(LaunchPlace.region(of: launch))
        }
    }

    /// Whether the forecast is good at the launch pad and, for launches near the user, also where they are.
    func isGoodToWatch(_ launch: Launch, now: Date = .now) -> Bool {
        guard let weather = launch.weather, thresholds.allows(weather) else { return false }
        // The user's own weather is not kept up for launches that are over.
        guard filter.area == .nearYou, launch.net > now else { return true }
        return launch.viewerWeather.map(thresholds.allows) ?? false
    }
}

/// Names for where launches happen, made from Launch Library's, such as "Vandenberg SFB, CA, USA".
enum LaunchPlace {
    /// A state or country and its spaceports.
    struct Region: Identifiable, Equatable {
        struct Spaceport: Identifiable, Equatable {
            /// The full name, which filters store.
            let name: String
            let launchCount: Int
            var id: String { name }
        }

        let name: String
        let isInUnitedStates: Bool
        let spaceports: [Spaceport]

        var id: String { name }
        var launchCount: Int { spaceports.map(\.launchCount).reduce(0, +) }
    }

    private static let states = [
        "AK": "Alaska", "AL": "Alabama", "CA": "California", "FL": "Florida", "GA": "Georgia", "HI": "Hawaii",
        "ME": "Maine", "NM": "New Mexico", "OK": "Oklahoma", "TX": "Texas", "VA": "Virginia"
    ]
    private static let countries = [
        "People's Republic of China": "China",
        "Republic of Kazakhstan": "Kazakhstan",
        "Federative Republic of Brazil": "Brazil",
        "Russian Federation": "Russia",
        "Islamic Republic of Iran": "Iran",
        "Republic of Korea": "South Korea",
        "Democratic People's Republic of Korea": "North Korea"
    ]

    /// For spaceports that Launch Library names without a country, such as "Andøya Spaceport".
    private static let countriesByCode = [
        "AUS": "Australia", "BRA": "Brazil", "CAN": "Canada", "CHN": "China", "ESP": "Spain", "FRA": "France",
        "GBR": "United Kingdom", "IND": "India", "IRN": "Iran", "ISR": "Israel", "JPN": "Japan", "KAZ": "Kazakhstan",
        "KOR": "South Korea", "NOR": "Norway", "NZL": "New Zealand", "OMN": "Oman", "PRT": "Portugal",
        "RUS": "Russia", "SWE": "Sweden"
    ]

    static func region(of launch: Launch) -> String {
        let locality = launch.location.locality
        if !locality.contains(", "), let country = countriesByCode[launch.country_code] { return country }
        return region(locality: locality)
    }

    /// The state for spaceports in the United States, and otherwise the country.
    static func region(locality: String) -> String {
        let parts = locality.components(separatedBy: ", ")
        guard let last = parts.last else { return locality }
        guard last == "USA", parts.count > 1 else { return countries[last] ?? last }
        let state = parts[parts.count - 2]
        return states[state] ?? state
    }

    /// The name without the state and country.
    static func shortName(_ place: String) -> String {
        place.components(separatedBy: ", ").first ?? place
    }

    /// The regions of some launches, by name. Chosen places without a launch are included, so that they can be removed.
    static func regions(of launches: [Launch], chosen: Set<String> = []) -> [Region] {
        var counts: [String: [String: Int]] = [:]
        var american: Set<String> = Set(states.values)
        for launch in launches {
            let region = region(of: launch)
            counts[region, default: [:]][launch.location.locality, default: 0] += 1
            if launch.country_code == "USA" { american.insert(region) }
        }
        for place in chosen {
            if place.contains(", ") {
                counts[region(locality: place), default: [:]][place, default: 0] += 0
            } else if counts[place] == nil, !counts.values.contains(where: { $0[place] != nil }) {
                counts[place] = [:]
            }
        }
        return counts.map { name, spaceports in
            Region(
                name: name,
                isInUnitedStates: american.contains(name),
                spaceports: spaceports.map { .init(name: $0.key, launchCount: $0.value) }.sorted { $0.name < $1.name })
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Where the user is, only roughly. It is kept on the phone.
struct Viewpoint: Codable, Equatable, Sendable {
    let latitude: Double
    let longitude: Double

    /// Rounds to a tenth of a degree, which is up to 7 miles and makes no difference to the sky.
    init(_ coordinate: CLLocationCoordinate2D) {
        latitude = (coordinate.latitude * 10).rounded() / 10
        longitude = (coordinate.longitude * 10).rounded() / 10
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// In meters.
    func distance(to coordinate: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }

    /// Whether a launch could be seen from here in good weather.
    func canSee(_ launch: Launch) -> Bool {
        distance(to: launch.location.coordinate) <= Self.range(of: launch, from: coordinate)
    }

    /// Roughly how far away a launch can be seen, in meters.
    ///
    /// By day only the exhaust trail stands out. At night the flame does, and around dusk and dawn the
    /// rocket climbs into sunlight while the ground is dark. Small rockets are fainter than this.
    private static func range(of launch: Launch, from coordinate: CLLocationCoordinate2D) -> Double {
        let miles: Double
        if launch.schedule.hasTime {
            switch SolarDay.sunAltitude(at: launch.net, coordinate: coordinate) {
            case (-3)...: miles = 100
            case (-15)...: miles = 500
            default: miles = 350
            }
        } else {
            // It could still be set to launch at night.
            miles = 350
        }
        return miles * ViewingThresholds.metersPerMile
    }

    /// The direction to look in, such as "northeast".
    func direction(to coordinate: CLLocationCoordinate2D) -> String {
        let radians = Double.pi / 180
        let (start, end) = (latitude * radians, coordinate.latitude * radians)
        let turn = (coordinate.longitude - longitude) * radians
        let bearing = atan2(sin(turn) * cos(end), cos(start) * sin(end) - sin(start) * cos(end) * cos(turn)) / radians
        let names = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
        return names[(Int((bearing / 45).rounded()) + 8) % 8]
    }
}
