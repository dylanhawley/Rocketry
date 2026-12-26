//
//  LaunchDetails.swift
//  Rocketry
//

import OSLog
import SwiftUI

/// The details downloaded for single launches, shared by every view that shows them.
///
/// The launch service allows 15 requests an hour, so the views ask here instead of downloading for themselves.
@MainActor
@Observable
final class LaunchDetails {
    static let shared = LaunchDetails()

    /// How long details stay fresh. Watching a launch closely then takes 10 requests an hour.
    nonisolated static let lifetime: TimeInterval = 6 * 60

    private var details: [String: LaunchDetailed] = [:]
    @ObservationIgnored private var attempts: [String: Date] = [:]
    @ObservationIgnored private var downloads: [String: Task<LaunchDetailed, Error>] = [:]
    private static let logger = Logger(subsystem: "com.dhawley.Rocketry", category: "details")

    subscript(launch: Launch) -> LaunchDetailed? {
        details[launch.code]?.removingStaleLiveMarks(net: launch.net)
    }

    /// Loads the details unless they are fresh. After an error the last ones stay.
    func load(_ launch: Launch, now: Date = .now) async {
        let code = launch.code
        guard downloads[code] == nil, now >= nextLoad(for: launch) else { return }
        attempts[code] = now

        // Leaving a page cancels its task. The download has its own, so that the next page can use the result.
        let download = Task { try await Self.download(code: code) }
        downloads[code] = download
        defer { downloads[code] = nil }
        do {
            let loaded = try await download.value
            details[code] = loaded
            launch.update(from: loaded)
        } catch {
            Self.logger.error("Details for \(code): \(error.localizedDescription)")
        }
    }

    /// Keeps the details fresh until the task is canceled.
    func follow(_ launch: Launch) async {
        while !Task.isCancelled {
            await load(launch)
            let wait = max(nextLoad(for: launch).timeIntervalSinceNow, 5)
            try? await Task.sleep(for: .seconds(wait))
        }
    }

    private func nextLoad(for launch: Launch) -> Date {
        guard let last = attempts[launch.code] else { return .distantPast }
        return Self.nextLoad(after: last, webcastStarts: details[launch.code]?.vid_urls.compactMap(\.start_time) ?? [])
    }

    /// When to look again. The start of a webcast is worth an earlier look, but not more than one a minute.
    nonisolated static func nextLoad(after last: Date, webcastStarts: [Date]) -> Date {
        let regular = last.addingTimeInterval(lifetime)
        let soonest = last.addingTimeInterval(60)
        let starts = webcastStarts.map { $0.addingTimeInterval(30) }.filter { $0 > last && $0 < regular }
        return starts.min().map { max($0, soonest) } ?? regular
    }

    private static func download(code: String) async throws -> LaunchDetailed {
        let url = LaunchResultCollection.baseURL.appending(path: "\(code)/", directoryHint: .isDirectory)
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let response = response as? HTTPURLResponse else { throw DownloadError.invalidResponse }
        switch response.statusCode {
        case 200: return try LaunchDetailed.decode(data)
        case 429: throw DownloadError.rateLimited
        default: throw DownloadError.serverError(statusCode: response.statusCode)
        }
    }
}

extension Launch {
    /// Takes on the time and status, which can change in the last minutes before a launch.
    func update(from details: LaunchDetailed) {
        if let newNet = details.net, newNet != net { net = newNet }
        if let precision = details.net_precision.flatMap({ NetPrecision(rawValue: $0.abbrev) }), precision != net_precision {
            net_precision = precision
        }
        if let newStatus = details.status.flatMap({ MissionStatus(rawValue: $0.abbrev) }), newStatus != status {
            status = newStatus
        }
    }

    /// Whether a webcast could be on air: around the time of the launch, or when the launch service says so.
    func mayBeLive(now: Date = .now) -> Bool {
        guard schedule.hasTime else { return false }
        let wait = net.timeIntervalSince(now)
        return abs(wait) < 60 * 60 || (isWebcastLive && abs(wait) < 12 * 60 * 60)
    }

    /// The launch to check for a live webcast. The request limit leaves room for one.
    static func liveCandidate(among launches: [Launch], now: Date = .now) -> Launch? {
        launches
            .filter { $0.mayBeLive(now: now) }
            .min {
                if $0.isWebcastLive != $1.isWebcastLive { return $0.isWebcastLive }
                return abs($0.net.timeIntervalSince(now)) < abs($1.net.timeIntervalSince(now))
            }
    }
}
