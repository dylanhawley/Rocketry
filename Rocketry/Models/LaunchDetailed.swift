//
//  LaunchDetailed.swift
//  Rocketry
//
//  Created by Dylan Hawley on 12/5/24.
//

import Foundation

/// The parts of a single launch's response that the list response leaves out,
/// and those that can change in the last minutes before a launch.
struct LaunchDetailed: Decodable {
    private(set) var vid_urls: [VidURL]
    let webcast_live: Bool?
    let timeline: [TimelineEvent]?
    let image: Photo?
    let net: Date?
    let net_precision: Abbreviated?
    let status: Abbreviated?
    let rocket: Rocket?

    /// The planned landings of the first stage and side boosters, as far as they are assigned.
    var boosterLandings: [Rocket.Landing] {
        rocket?.launcher_stage?.compactMap(\.landing) ?? []
    }

    /// The videos with a usable link, best first.
    ///
    /// One that is live comes before the rest, and then one that can play inside the app.
    var webcasts: [VidURL] {
        vid_urls
            .filter { $0.destination != nil }
            .sorted { $0.rank > $1.rank }
    }

    /// The video to feature, if there is one with a usable link.
    var featuredVideo: VidURL? { webcasts.first }

    /// The details without live marks that were left on after the launch.
    ///
    /// The launch service can keep a video marked as live for days after the stream ended. From an hour after
    /// the launch, the launch itself has to be marked as live too, and after 12 hours no mark counts.
    func removingStaleLiveMarks(net: Date, now: Date = .now) -> LaunchDetailed {
        let elapsed = now.timeIntervalSince(net)
        guard elapsed >= 12 * 60 * 60 || (elapsed >= 60 * 60 && webcast_live != true) else { return self }
        var details = self
        for index in details.vid_urls.indices { details.vid_urls[index].live = false }
        return details
    }

    /// What happens during the countdown and flight, in order.
    var flightSteps: [FlightStep] {
        (timeline ?? [])
            .compactMap { event in
                TimeInterval(iso8601Duration: event.relative_time).map {
                    FlightStep(name: FlightStep.name(for: event.type.abbrev), offset: $0)
                }
            }
            .sorted { $0.offset < $1.offset }
    }

    static func decode(_ data: Data) throws -> LaunchDetailed {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(LaunchDetailed.self, from: data)
    }

    struct Abbreviated: Decodable {
        let abbrev: String
    }

    struct Rocket: Decodable {
        let launcher_stage: [Stage]?

        struct Stage: Decodable {
            let landing: Landing?
        }

        struct Landing: Decodable {
            let attempt: Bool?
            /// "RTLS" for a return to the launch site and "ASDS" for a ship.
            let type: Abbreviated?
            /// Kilometers from the pad.
            let downrange_distance: Double?
            let landing_location: Place?
        }

        struct Place: Decodable {
            let abbrev: String?
            /// Ships have no coordinates.
            let latitude: Double?
            let longitude: Double?
        }
    }

    struct Photo: Decodable {
        let image_url: String?
        let credit: String?
    }

    struct TimelineEvent: Decodable {
        let type: Abbreviated
        let relative_time: String
    }

    struct VidURL: Decodable {
        let priority: Int?
        let title: String?
        let publisher: String?
        let feature_image: String?
        let url: String
        let start_time: Date?
        fileprivate(set) var live: Bool?

        var isLive: Bool { live == true }

        var destination: URL? {
            guard let url = URL(string: url), ["https", "http"].contains(url.scheme) else { return nil }
            return url
        }

        /// Who streams the video, or else the site it is on.
        var source: String {
            if let publisher, !publisher.isEmpty { return publisher }
            return destination?.host()?.replacing("www.", with: "") ?? "Webcast"
        }

        /// The identifier of a YouTube video, which can play inside the app.
        var youTubeID: String? {
            guard let destination, let host = destination.host()?.lowercased() else { return nil }
            let path = destination.pathComponents.filter { $0 != "/" }
            let id: String?
            if host == "youtu.be" {
                id = path.first
            } else if host == "youtube.com" || host.hasSuffix(".youtube.com") {
                if path.first == "watch" {
                    id = URLComponents(url: destination, resolvingAgainstBaseURL: false)?
                        .queryItems?.first { $0.name == "v" }?.value
                } else if let first = path.first, ["live", "embed"].contains(first) {
                    id = path.dropFirst().first
                } else {
                    id = nil
                }
            } else {
                id = nil
            }
            // The identifier goes into a web page, so nothing but the expected characters may pass.
            guard let id, id.wholeMatch(of: /[A-Za-z0-9_-]{6,20}/) != nil else { return nil }
            return id
        }

        fileprivate var rank: (Int, Int, Int) {
            (isLive ? 1 : 0, youTubeID != nil ? 1 : 0, priority ?? 0)
        }
    }
}

/// A moment in the countdown or flight, such as stage separation.
struct FlightStep: Equatable {
    let name: String
    /// Seconds from liftoff, negative before it.
    let offset: TimeInterval

    /// Spells out the abbreviations that only enthusiasts know.
    static func name(for abbreviation: String) -> String {
        switch abbreviation {
        case "GO for Prop Load": "Go for fueling"
        case "Prop Load": "Fueling starts"
        case "Stage 1 LOX Load": "First stage oxygen"
        case "Stage 2 LOX Load": "Second stage oxygen"
        case "Engine Chill": "Engine chill"
        case "Startup": "Computers take over"
        case "Tank Press": "Tanks pressurized"
        case "GO for Launch": "Go for launch"
        case "MECO": "Main engine cutoff"
        case "Stage 2 Separation": "Stage separation"
        case "SES", "SES-1": "Second stage ignition"
        case "SECO", "SECO-1": "Second stage cutoff"
        case "SES-2": "Second stage reignition"
        case "SECO-2": "Second stage final cutoff"
        case "Fairing Separation": "Fairing separation"
        case "Entry Burn Startup": "Entry burn starts"
        case "Entry Burn Shutdown": "Entry burn ends"
        case "Stage 1 Landing Burn": "Landing burn"
        case "Stage 1 Landing": "Booster landing"
        case "Payload Separation": "Payload separation"
        default: abbreviation
        }
    }
}

extension TimeInterval {
    /// Reads a duration such as "-PT38M", "PT1M7S" or "P0D".
    init?(iso8601Duration text: String) {
        let pattern = /(-)?P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)(?:\.\d+)?S)?)?/
        guard let match = text.wholeMatch(of: pattern) else { return nil }
        let (_, sign, days, hours, minutes, seconds) = match.output
        guard days != nil || hours != nil || minutes != nil || seconds != nil else { return nil }
        func number(_ part: Substring?) -> Double { part.flatMap { Double($0) } ?? 0 }
        let total = ((number(days) * 24 + number(hours)) * 60 + number(minutes)) * 60 + number(seconds)
        self = sign == nil ? total : -total
    }
}
