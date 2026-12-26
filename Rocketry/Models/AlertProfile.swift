//
//  AlertProfile.swift
//  Rocketry
//

import Foundation

/// One kind of launch that the user is reminded of without picking each launch.
struct LaunchAlert: Identifiable, Equatable, Sendable {
    var id = UUID()
    /// The names of the chosen rockets, or empty for any.
    var rockets: Set<String> = []
    /// Only launches where a booster is planned to land back at the launch site.
    var onlyBoosterReturns = false
    /// Where, and in which forecast.
    var filter = LaunchFilter()
    /// Whether the user also hears about these launches a few days ahead.
    var isEarly = true

    var rocketsText: String {
        switch rockets.count {
        case 0: "Any Rocket"
        case 1, 2: rockets.sorted().joined(separator: ", ")
        default: "\(rockets.count) Rockets"
        }
    }

    /// The conditions, such as "Near You · Good to Watch".
    var detailText: String {
        onlyBoosterReturns ? "\(filter.text) · Booster Return" : filter.text
    }

    /// Whether it asks for the same launches as another alert.
    func isSame(as other: LaunchAlert) -> Bool {
        rockets == other.rockets && onlyBoosterReturns == other.onlyBoosterReturns && filter == other.filter
    }

    /// Alerts to add with one tap.
    static let suggestions = [
        LaunchAlert(filter: LaunchFilter(area: .nearYou, onlyGoodToWatch: true)),
        LaunchAlert(rockets: ["Starship"], filter: LaunchFilter(area: .worldwide)),
        LaunchAlert(rockets: ["Falcon Heavy"], onlyBoosterReturns: true, filter: LaunchFilter(area: .worldwide))
    ]
}

/// All alerts that the user made. A launch gets a reminder if any of them covers it.
struct AlertProfile: Equatable, Sendable {
    var alerts: [LaunchAlert] = []

    /// Whether an alert depends on where the user is.
    var usesLocation: Bool { alerts.contains { $0.filter.area == .nearYou } }

    func matchers(thresholds: ViewingThresholds, viewpoint: Viewpoint?) -> [AlertMatcher] {
        alerts.map {
            AlertMatcher(alert: $0, matcher: LaunchMatcher(filter: $0.filter, thresholds: thresholds, viewpoint: viewpoint))
        }
    }
}

/// Lets user defaults store the alerts as text.
extension AlertProfile: RawRepresentable {
    private struct Stored: Codable {
        let id: UUID
        let rockets: [String]
        let onlyBoosterReturns: Bool
        let filter: String
        let isEarly: Bool
    }

    init?(rawValue: String) {
        guard let stored = try? JSONDecoder().decode([Stored].self, from: Data(rawValue.utf8)) else { return nil }
        alerts = stored.compactMap { stored in
            LaunchFilter(rawValue: stored.filter).map {
                LaunchAlert(
                    id: stored.id, rockets: Set(stored.rockets), onlyBoosterReturns: stored.onlyBoosterReturns,
                    filter: $0, isEarly: stored.isEarly)
            }
        }
    }

    var rawValue: String {
        let stored = alerts.map {
            Stored(
                id: $0.id, rockets: $0.rockets.sorted(), onlyBoosterReturns: $0.onlyBoosterReturns,
                filter: $0.filter.rawValue, isEarly: $0.isEarly)
        }
        let encoder = JSONEncoder()
        // Equal alerts need equal text, because Swift compares them by it.
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(stored)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }
}

/// Decides whether an alert covers a launch.
struct AlertMatcher {
    let alert: LaunchAlert
    let matcher: LaunchMatcher

    func matches(_ launch: Launch) -> Bool {
        isCandidate(launch) && matcher.matches(launch)
    }

    /// Whether it covers a launch if the forecast allows.
    func isCandidate(_ launch: Launch) -> Bool {
        (alert.rockets.isEmpty || alert.rockets.contains(launch.vehicle))
            && (!alert.onlyBoosterReturns || launch.boosterReturns == true)
            && matcher.isInArea(launch)
    }

    /// Where the user is, if this alert is for launches that are good to watch from there.
    var goodViewpoint: Viewpoint? {
        alert.filter.area == .nearYou && alert.filter.onlyGoodToWatch ? matcher.viewpoint : nil
    }
}
