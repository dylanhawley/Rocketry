//
//  Launch.swift
//  Rocketry
//
//  Created by Dylan Hawley on 7/4/24.
//

import SwiftUI
import SwiftData

@Model
class Launch {
    /// A unique identifier associated with each launch.
    @Attribute(.unique) var code: String

    var url: String
    var status: MissionStatus?
    var last_updated: Date
    var net: Date
    var window_start: Date
    var window_end: Date
    var net_precision: NetPrecision?
    var launch_service_provider: String
    var vehicle: String
    var mission: String
    var details: String
    var orbit: String
    var country_code: String
    var location: Location
    var timezone_name: String
    var weather: WeatherModel?
    /// The weather where the user is, for launches they could see from there.
    var viewerWeather: WeatherModel?
    /// Whether a webcast was on air when the launches were last downloaded.
    var isWebcastLive: Bool = false
    /// Whether a booster is planned to land back at the launch site, or `nil` if the source did not say.
    var boosterReturns: Bool?

    /// Creates a new launch from the specified values.
    init(
        code: String,
        url: String,
        status: String,
        last_updated: Date,
        net: Date,
        window_start: Date,
        window_end: Date,
        net_precision: String,
        launch_service_provider: String,
        vehicle: String,
        mission: String,
        details: String,
        orbit: String,
        pad: String,
        pad_locality: String,
        pad_details: String,
        country_code: String,
        longitude: Double,
        latitude: Double,
        timezone_name: String,
        weather: WeatherModel? = nil,
        isWebcastLive: Bool = false,
        boosterReturns: Bool? = nil
    ) {
        self.code = code
        self.url = url
        self.status = MissionStatus(rawValue: status)
        self.last_updated = last_updated
        self.net = net
        self.window_start = window_start
        self.window_end = window_end
        self.net_precision = NetPrecision(rawValue: net_precision)
        self.launch_service_provider = launch_service_provider
        self.vehicle = vehicle
        self.mission = mission
        self.details = details
        self.orbit = orbit
        self.country_code = country_code
        self.location = Location(name: pad, locality: pad_locality, longitude: longitude, latitude: latitude, details: pad_details)
        self.timezone_name = timezone_name
        self.weather = weather
        self.isWebcastLive = isWebcastLive
        self.boosterReturns = boosterReturns
    }
}

/// Represents the status of a launch.
enum MissionStatus: String, Codable {
    case tbd = "TBD"
    case tbc = "TBC"
    case go = "Go"
    case hold = "Hold"
    case inFlight = "In Flight"
    case deployed = "Deployed"
    case success = "Success"
    case partialFailure = "Partial Failure"
    case failure = "Failure"

    /// Provides a human-readable abbreviation of the status.
    var abbrev: String { rawValue }

    /// Provides a human-readable description of the status.
    var description: String {
        switch self {
        case .tbd: return "To Be Determined"
        case .tbc: return "To Be Confirmed"
        case .go: return "Go for Launch"
        case .hold: return "On Hold"
        case .inFlight: return "Launch In Flight"
        case .deployed: return "Payload Deployed"
        case .success: return "Launch Successful"
        case .partialFailure: return "Partial Failure"
        case .failure: return "Launch Failure"
        }
    }

    var displayColor: Color {
        switch self {
        case .tbd, .tbc: return .yellow
        case .hold, .partialFailure: return .orange
        case .go, .deployed, .success: return .green
        case .inFlight: return .blue
        case .failure: return .red
        }
    }

    var iconName: String {
        switch self {
        case .tbd, .tbc: return "questionmark.circle"
        case .go: return "go.circle"
        case .hold: return "pause.circle"
        case .inFlight: return "arrow.trianglehead.counterclockwise"
        case .deployed, .success: return "checkmark.circle"
        case .partialFailure: return "exclamationmark.triangle"
        case .failure: return "xmark.circle"
        }
    }
}

extension Launch {
    var schedule: LaunchSchedule {
        LaunchSchedule(net: net, precision: net_precision)
    }

    var timeZone: TimeZone {
        TimeZone(identifier: timezone_name) ?? .current
    }
}

// A string represenation of the launch.
extension Launch: CustomStringConvertible {
    var description: String {
        "\(code) \(mission) \(vehicle) \(location.name)"
    }
}

extension Launch {
    /// A filter that checks for text in the launch's mission, vehicle, provider and details.
    static func predicate(
        searchText: String,
        onlyFutureLaunches: Bool = false,
        onlyPastLaunches: Bool = false,
        startDate: Date? = nil,
        endDate: Date? = nil
    ) -> Predicate<Launch> {
        let now = Date()
        let earliest = max(startDate ?? .distantPast, onlyFutureLaunches ? now : .distantPast)
        let latest = min(endDate ?? .distantFuture, onlyPastLaunches ? now : .distantFuture)

        return #Predicate<Launch> { launch in
            (searchText.isEmpty ||
             launch.mission.localizedStandardContains(searchText) ||
             launch.vehicle.localizedStandardContains(searchText) ||
             launch.launch_service_provider.localizedStandardContains(searchText) ||
             launch.details.localizedStandardContains(searchText)) &&
            launch.net > earliest && launch.net <= latest
        }
    }
}

/// Ensure that the model's conformance to Identifiable is public.
extension Launch: Identifiable {}

extension String {
    /// Returns a copy of the string without any parenthesized text (and the parentheses themselves).
    func removingParenthesizedText() -> String {
        self.replacingOccurrences(
            of: "\\(.*?\\)",
            with: "",
            options: .regularExpression,
            range: nil
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
