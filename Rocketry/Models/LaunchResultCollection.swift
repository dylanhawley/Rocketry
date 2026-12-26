//
//  LaunchResultCollection.swift
//  Rocketry
//
//  Created by Dylan Hawley on 10/30/23.
//

import Foundation
import OSLog

/// A page of launches from Launch Library 2, version 2.3.0.
struct LaunchResultCollection: Decodable {
    let results: [Result]
    /// How many launches were left out because they could not be read.
    let skippedCount: Int

    private enum CodingKeys: String, CodingKey {
        case results
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decoded = try container.decode([FailableResult].self, forKey: .results)
        results = decoded.compactMap(\.result)
        skippedCount = decoded.count - results.count
        if results.isEmpty, let error = decoded.lazy.compactMap(\.error).first {
            throw error
        }
    }

    /// Keeps one malformed launch from discarding the whole page.
    private struct FailableResult: Decodable {
        let result: Result?
        let error: Error?

        init(from decoder: Decoder) throws {
            do {
                result = try Result(from: decoder)
                error = nil
            } catch {
                result = nil
                self.error = error
            }
        }
    }

    struct Result: Decodable {
        let id: String
        let url: String
        let name: String
        let status: Status
        let last_updated: Date
        let net: Date
        let window_start: Date?
        let window_end: Date?
        let net_precision: NetPrecision?
        let launch_service_provider: LaunchServiceProvider
        let rocket: Rocket
        let mission: Mission?
        let pad: Pad
        let webcast_live: Bool?

        struct Status: Decodable {
            let abbrev: String
        }

        struct NetPrecision: Decodable {
            let abbrev: String
        }

        struct LaunchServiceProvider: Decodable {
            let name: String
        }

        struct Rocket: Decodable {
            let configuration: RocketConfiguration
            let launcher_stage: [Stage]?

            struct RocketConfiguration: Decodable {
                let name: String
            }

            /// A first stage or a side booster.
            struct Stage: Decodable {
                let landing: Landing?

                struct Landing: Decodable {
                    let attempt: Bool?
                    let type: LandingType?

                    struct LandingType: Decodable {
                        let abbrev: String
                    }
                }
            }
        }

        struct Mission: Decodable {
            let name: String
            let description: String?
            let orbit: Orbit?

            struct Orbit: Decodable {
                let abbrev: String
            }
        }

        struct Pad: Decodable {
            let name: String
            let latitude: Double
            let longitude: Double
            let country: Country?
            let location: PadLocation

            struct Country: Decodable {
                let alpha_3_code: String
            }

            struct PadLocation: Decodable {
                let name: String
                let description: String?
                let timezone_name: String
            }
        }
    }
}

/// A server that provides launches. Both use Launch Library's format.
enum LaunchSource {
    /// Rocketry's own server, which keeps a copy of Launch Library's launches and has no request limit.
    case rocketry
    /// Launch Library itself, which allows 15 requests an hour. It is asked when Rocketry's server can't help.
    case launchLibrary

    func listURL(now: Date = .now) -> URL {
        switch self {
        case .rocketry: URL(string: "https://api.rocketry.app/v1/launches")!
        case .launchLibrary: LaunchResultCollection.url(now: now)
        }
    }

    func detailURL(code: String) -> URL {
        switch self {
        case .rocketry: listURL().appending(path: code, directoryHint: .notDirectory)
        case .launchLibrary: LaunchResultCollection.baseURL.appending(path: code, directoryHint: .isDirectory)
        }
    }

    /// Downloads from Rocketry's server, or from Launch Library if that fails for any reason.
    static func load<Value: Sendable>(
        _ url: @Sendable (LaunchSource) -> URL,
        session: URLSession = .shared,
        decode: @Sendable (Data) throws -> Value
    ) async throws -> (value: Value, source: LaunchSource) {
        do {
            // A server that is down should not hold up the launches for long.
            let request = URLRequest(url: url(.rocketry), timeoutInterval: 10)
            return (try decode(try await data(for: request, session: session)), .rocketry)
        } catch {
            try Task.checkCancellation()
            logger.error("Rocketry's server: \(error.localizedDescription)")
        }
        let request = URLRequest(url: url(.launchLibrary))
        return (try decode(try await data(for: request, session: session)), .launchLibrary)
    }

    private static let logger = Logger(subsystem: "com.dhawley.Rocketry", category: "source")

    private static func data(for request: URLRequest, session: URLSession) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw DownloadError.invalidResponse }
        switch response.statusCode {
        case 200: return data
        case 429: throw DownloadError.rateLimited
        default: throw DownloadError.serverError(statusCode: response.statusCode)
        }
    }
}

// Fetch new data.
extension LaunchResultCollection {
    static let baseURL = URL(string: "https://ll.thespacedevs.com/2.3.0/launches/")!

    /// How far back the list of past launches goes.
    static let historyDays = 7

    /// The query for the last week's launches and as many upcoming ones as fit on a page.
    static func url(now: Date = .now) -> URL {
        let start = now.addingTimeInterval(-Double(historyDays) * 24 * 60 * 60)
        return baseURL.appending(queryItems: [
            URLQueryItem(name: "net__gte", value: start.formatted(.iso8601)),
            URLQueryItem(name: "ordering", value: "net"),
            URLQueryItem(name: "limit", value: "100")
        ])
    }

    static func decode(_ data: Data) throws -> LaunchResultCollection {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(LaunchResultCollection.self, from: data)
        } catch let error as DecodingError {
            throw DownloadError.decodingError(error: error)
        } catch {
            throw DownloadError.wrongDataFormat(error: error)
        }
    }

    /// Gets and decodes the latest launch data.
    static func fetchResults() async throws -> LaunchResultCollection {
        try await LaunchSource.load({ $0.listURL() }, decode: { try decode($0) }).value
    }
}

enum DownloadError: Error, LocalizedError {
    case wrongDataFormat(error: Error)
    case decodingError(error: DecodingError)
    case invalidResponse
    case serverError(statusCode: Int)
    case rateLimited

    var errorDescription: String? {
        switch self {
        case .wrongDataFormat(let error):
            return "Data format error: \(error.localizedDescription)"
        case .decodingError(let error):
            switch error {
            case .keyNotFound(let key, let context):
                return "Could not find key '\(key.stringValue)' in JSON: \(context.debugDescription)"
            case .valueNotFound(let type, let context):
                return "Could not find value of type '\(type)' in JSON: \(context.debugDescription)"
            case .typeMismatch(let type, let context):
                return "Type '\(type)' mismatch: \(context.debugDescription)"
            case .dataCorrupted(let context):
                return "Data corrupted: \(context.debugDescription)"
            @unknown default:
                return "Unknown decoding error: \(error.localizedDescription)"
            }
        case .invalidResponse:
            return "Invalid response from server"
        case .serverError(let statusCode):
            return "Server error with status code: \(statusCode)"
        case .rateLimited:
            return "Too many requests to the launch service. Try again in a few minutes."
        }
    }
}
