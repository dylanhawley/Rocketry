//
//  Feedback.swift
//  Rocketry
//

import UIKit

/// A message from the feedback form. Rocketry's server emails it to the developer.
struct Feedback: Encodable, Equatable {
    enum Kind: String, Encodable, CaseIterable, Identifiable {
        case bug, feature, other

        var id: Self { self }

        var name: String {
            switch self {
            case .bug: "Bug"
            case .feature: "Feature"
            case .other: "Other"
            }
        }

        var prompt: String {
            switch self {
            case .bug: "What went wrong, and what were you doing when it happened?"
            case .feature: "What would you like Rocketry to do?"
            case .other: "What's on your mind?"
            }
        }
    }

    /// The app version, iOS version and device model, which help to find a bug.
    struct Details: Equatable {
        let appVersion: String
        let system: String
        let device: String

        @MainActor static var current: Details {
            let info = Bundle.main.infoDictionary
            let version = info?["CFBundleShortVersionString"] as? String ?? "?"
            let build = info?["CFBundleVersion"] as? String ?? "?"
            var name = utsname()
            uname(&name)
            let model = withUnsafeBytes(of: &name.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return Details(
                appVersion: "\(version) (\(build))",
                system: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
                device: model
            )
        }

        var text: String { "Rocketry \(appVersion), \(system), \(device)" }
    }

    /// The longest message that the server takes, counted in Unicode scalars as the server does.
    static let maxLength = 4000

    let kind: Kind
    let message: String
    let email: String
    let appVersion: String?
    let system: String?
    let device: String?

    private enum CodingKeys: String, CodingKey {
        case kind, message, email, system, device
        case appVersion = "app_version"
    }

    init(kind: Kind, message: String, email: String, details: Details?) {
        self.kind = kind
        self.message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        self.email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        appVersion = details?.appVersion
        system = details?.system
        device = details?.device
    }

    var isTooLong: Bool { message.unicodeScalars.count > Self.maxLength }

    /// Whether the email address is left out or looks like one.
    var hasUsableEmail: Bool { email.isEmpty || email.wholeMatch(of: /[^\s@]+@[^\s@]+\.[^\s@]+/) != nil }

    var canSend: Bool { !message.isEmpty && !isTooLong && hasUsableEmail }

    var request: URLRequest {
        get throws {
            var request = URLRequest(url: URL(string: "https://api.rocketry.app/v1/feedback")!, timeoutInterval: 20)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(self)
            return request
        }
    }

    func send() async throws {
        let (_, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 204 else { throw SendError(statusCode: status) }
    }

    enum SendError: LocalizedError, Equatable {
        case refused, tooMany, unavailable

        init(statusCode: Int) {
            self = switch statusCode {
            case 400: .refused
            case 429: .tooMany
            default: .unavailable
            }
        }

        var errorDescription: String? {
            switch self {
            case .refused: "Check that your email address is right, or leave it out."
            case .tooMany: "Too much feedback was sent today. Try again tomorrow."
            case .unavailable: "Rocketry's server can't be reached right now. Try again later."
            }
        }
    }
}
