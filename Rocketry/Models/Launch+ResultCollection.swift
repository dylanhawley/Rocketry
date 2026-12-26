//
//  Launch+ResultCollection.swift
//  Rocketry
//
//  Created by Dylan Hawley on 7/11/24.
//

import SwiftData
import OSLog
import WeatherKit
import CoreLocation

extension Launch {
    convenience init(from result: LaunchResultCollection.Result) {
        self.init(
            code: result.id,
            url: result.url,
            status: result.status.abbrev,
            last_updated: result.last_updated,
            net: result.net,
            window_start: result.window_start ?? result.net,
            window_end: result.window_end ?? result.net,
            net_precision: result.net_precision?.abbrev ?? "",
            launch_service_provider: result.launch_service_provider.name,
            vehicle: result.rocket.configuration.name,
            mission: result.missionName,
            details: result.mission?.description ?? "Mission details have not been announced.",
            orbit: result.mission?.orbit?.abbrev ?? "TBD",
            pad: result.pad.name,
            pad_locality: result.pad.location.name,
            pad_details: result.pad.location.description ?? "",
            country_code: result.pad.country?.alpha_3_code ?? "",
            longitude: result.pad.longitude,
            latitude: result.pad.latitude,
            timezone_name: result.pad.location.timezone_name,
            isWebcastLive: result.webcast_live ?? false,
            boosterReturns: result.rocket.hasReturningBooster
        )
    }

    /// Takes on newly downloaded values, keeping the weather already stored.
    func update(from other: Launch) {
        url = other.url
        status = other.status
        last_updated = other.last_updated
        net = other.net
        window_start = other.window_start
        window_end = other.window_end
        net_precision = other.net_precision
        launch_service_provider = other.launch_service_provider
        vehicle = other.vehicle
        mission = other.mission
        details = other.details
        orbit = other.orbit
        country_code = other.country_code
        location = other.location
        timezone_name = other.timezone_name
        isWebcastLive = other.isWebcastLive
        // Launch Library itself, the fallback, does not say it in its list.
        boosterReturns = other.boosterReturns ?? boosterReturns
    }

    /// Forecasts reach ten days ahead.
    static let forecastPeriod: TimeInterval = 10 * 24 * 60 * 60

    /// Whether the forecast should be loaded, if there is one yet. Launches that already happened keep the weather they had.
    func needsWeather(within period: TimeInterval = Launch.forecastPeriod, now: Date = .now) -> Bool {
        guard schedule.hasTime, net < now.addingTimeInterval(period) else { return false }
        return weather == nil || net > now.addingTimeInterval(-60 * 60)
    }
}

extension LaunchResultCollection.Result.Rocket {
    var hasReturningBooster: Bool? {
        launcher_stage?.contains { $0.landing?.attempt != false && $0.landing?.type?.abbrev == "RTLS" }
    }
}

extension LaunchResultCollection.Result {
    /// The mission's name, or the part after the bar in "Falcon 9 | Mission" when there is no mission yet.
    var missionName: String {
        if let mission { return mission.name }
        return name.components(separatedBy: " | ").last ?? name
    }
}

extension LaunchResultCollection {
    fileprivate static let logger = Logger(subsystem: "com.dhawley.Rocketry", category: "parsing")

    /// Loads new launches, updates known ones and deletes outdated ones.
    ///
    /// Launch Library, the fallback, allows 15 requests an hour, so nothing is downloaded if the last
    /// successful refresh is more recent than `minimumInterval`.
    /// - Parameter canDelete: Pass `false` while a launch is on screen, since it could be the one deleted.
    /// - Returns: Whether anything was downloaded.
    @MainActor
    @discardableResult
    static func refresh(
        modelContext: ModelContext,
        minimumInterval: TimeInterval = 0,
        canDelete: Bool = true
    ) async throws -> Bool {
        if let lastRefresh = AppSettings.lastRefresh,
           abs(lastRefresh.timeIntervalSinceNow) < minimumInterval {
            return false
        }

        logger.debug("Refreshing the data store...")
        let collection = try await fetchResults()
        logger.debug("Loaded \(collection.results.count) launches, skipped \(collection.skippedCount)")

        let launches = try store(collection, in: modelContext, canDelete: canDelete)
        AppSettings.lastRefresh = .now

        // The launches are already on screen by now; the weather fills in as it arrives.
        await updateWeather(for: launches.filter { $0.needsWeather() })
        try modelContext.save()
        logger.debug("Refresh complete.")
        return true
    }

    /// Loads the forecast at the launch pads and, for launches the user could see, where they are.
    @MainActor
    static func updateWeather(for launches: [Launch]) async {
        let viewpoint = AppSettings.usesLocation ? AppSettings.viewpoint : nil
        await withTaskGroup(of: (Int, isViewer: Bool, WeatherModel?).self) { group in
            for (index, launch) in launches.enumerated() {
                let date = launch.net
                let coordinate = launch.location.coordinate
                group.addTask { (index, false, await forecast(for: coordinate, at: date)) }
                if let viewpoint, viewpoint.canSee(launch) {
                    group.addTask { (index, true, await forecast(for: viewpoint.coordinate, at: date)) }
                }
            }
            for await (index, isViewer, weather) in group {
                guard let weather else { continue }
                if isViewer { launches[index].viewerWeather = weather } else { launches[index].weather = weather }
            }
        }
    }

    /// The weather during the hour after a date, or `nil` if it could not be loaded.
    private static func forecast(for coordinate: CLLocationCoordinate2D, at date: Date) async -> WeatherModel? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let hour: WeatherQuery = .hourly(startDate: date, endDate: date.addingTimeInterval(3600))
        do {
            return try await WeatherService.shared.weather(for: location, including: hour).first
                .map { WeatherModel(hourWeather: $0) }
        } catch {
            logger.error("Weather at \(coordinate.latitude), \(coordinate.longitude): \(error.localizedDescription)")
            return nil
        }
    }

    /// The saved launches that were withdrawn or are too old to keep.
    func outdated(among launches: [Launch], now: Date = .now) -> [Launch] {
        let codes = Set(results.map(\.id))
        let oldest = now.addingTimeInterval(-Double(Self.historyDays) * 24 * 60 * 60)
        // A launch missing from the period that the page covers was withdrawn.
        let lastCovered = skippedCount == 0 ? results.map(\.net).max() : nil
        return launches.filter { launch in
            !codes.contains(launch.code) && (launch.net < oldest || lastCovered.map { launch.net < $0 } == true)
        }
    }

    /// Saves the downloaded launches and returns the stored ones.
    @MainActor
    @discardableResult
    static func store(
        _ collection: LaunchResultCollection,
        in modelContext: ModelContext,
        canDelete: Bool = true,
        now: Date = .now
    ) throws -> [Launch] {
        let existing = try modelContext.fetch(FetchDescriptor<Launch>())
        var byCode = Dictionary(existing.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
        var stored: [Launch] = []

        for result in collection.results {
            let launch = Launch(from: result)
            if let known = byCode[launch.code] {
                known.update(from: launch)
                stored.append(known)
            } else {
                modelContext.insert(launch)
                byCode[launch.code] = launch
                stored.append(launch)
            }
        }

        if canDelete {
            collection.outdated(among: existing, now: now).forEach(modelContext.delete)
        }

        try modelContext.save()
        return stored
    }
}
