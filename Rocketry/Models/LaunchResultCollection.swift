//
//  LaunchResultCollection.swift
//  Rocketry
//
//  Created by Dylan Hawley on 10/30/23.
//

import Foundation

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

            struct RocketConfiguration: Decodable {
                let name: String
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

    /// Gets and decodes the latest launch data from the server.
    static func fetchResults() async throws -> LaunchResultCollection {
        let (data, response) = try await URLSession.shared.data(from: url())

        guard let httpResponse = response as? HTTPURLResponse else {
            throw DownloadError.invalidResponse
        }
        switch httpResponse.statusCode {
        case 200: return try decode(data)
        case 429: throw DownloadError.rateLimited
        default: throw DownloadError.serverError(statusCode: httpResponse.statusCode)
        }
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
