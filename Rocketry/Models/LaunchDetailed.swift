//
//  LaunchDetailed.swift
//  Rocketry
//
//  Created by Dylan Hawley on 12/5/24.
//

import Foundation

/// The parts of a single launch's response that the list response leaves out.
struct LaunchDetailed: Decodable {
    let vid_urls: [VidURL]

    /// The video to feature, if there is one with a usable link.
    var featuredVideo: VidURL? {
        vid_urls
            .filter { URL(string: $0.url) != nil }
            .max { ($0.priority ?? 0) < ($1.priority ?? 0) }
    }

    struct VidURL: Decodable {
        let priority: Int?
        let title: String?
        let feature_image: String?
        let url: String
    }

    @MainActor private static var recent: [String: (launch: LaunchDetailed, loaded: Date)] = [:]

    /// Loads a launch, or reuses the last response for five minutes. The service allows 15 requests an hour.
    @MainActor
    static func fetch(code: String) async throws -> LaunchDetailed {
        if let known = recent[code], abs(known.loaded.timeIntervalSinceNow) < 5 * 60 { return known.launch }
        let launch = try await download(code: code)
        recent[code] = (launch, .now)
        return launch
    }

    private static func download(code: String) async throws -> LaunchDetailed {
        let url = LaunchResultCollection.baseURL.appending(path: "\(code)/", directoryHint: .isDirectory)
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw DownloadError.invalidResponse
        }
        return try JSONDecoder().decode(LaunchDetailed.self, from: data)
    }
}
