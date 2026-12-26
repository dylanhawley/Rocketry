//
//  ReviewRequest.swift
//  Rocketry
//

import StoreKit
import SwiftUI

/// Decides when to ask for an App Store review: rarely, and only people who keep coming back.
struct ReviewHistory: Codable, Equatable {
    static let requiredDays = 5
    static let requiredPeriod: TimeInterval = 14 * 24 * 60 * 60
    /// iOS allows three requests a year. The app keeps its own, lower limit.
    static let minimumInterval: TimeInterval = 365 * 24 * 60 * 60

    /// The first and last time a launch was opened, and on how many days, since the last request.
    private(set) var firstVisit: Date?
    private(set) var lastVisit: Date?
    private(set) var days = 0
    private(set) var lastRequest: Date?

    mutating func recordVisit(at now: Date = .now, calendar: Calendar = .current) {
        if let lastVisit, calendar.isDate(lastVisit, inSameDayAs: now) { return }
        firstVisit = firstVisit ?? now
        lastVisit = now
        days += 1
    }

    /// Starts over, so that another request also takes new use of the app.
    mutating func recordRequest(at now: Date = .now) {
        self = ReviewHistory()
        lastRequest = now
    }

    func isDue(at now: Date = .now) -> Bool {
        guard let firstVisit, days >= Self.requiredDays,
              now.timeIntervalSince(firstVisit) >= Self.requiredPeriod else { return false }
        return lastRequest.map { now.timeIntervalSince($0) >= Self.minimumInterval } ?? true
    }

    /// Whether closing a launch's page is a fair time to ask: not after bad news, or with liftoff close.
    static func isGoodMoment(status: MissionStatus?, net: Date, now: Date = .now) -> Bool {
        switch status {
        case .success, .deployed: true
        case .hold, .inFlight, .partialFailure, .failure: false
        case .tbd, .tbc, .go, nil: net.timeIntervalSince(now) > 60 * 60
        }
    }
}

extension ReviewHistory {
    private static let defaultsKey = "reviewHistory"

    static func load(from defaults: UserDefaults = .standard) -> ReviewHistory {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .init()
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.defaultsKey)
    }
}

extension View {
    /// Asks for a review, if one is due, once the user is back on the list from a launch's page.
    func requestsReview(afterClosing launch: Launch?, isSearching: Bool) -> some View {
        modifier(ReviewRequest(launch: launch, isSearching: isSearching))
    }
}

private struct ReviewRequest: ViewModifier {
    let launch: Launch?
    let isSearching: Bool
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase
    @State private var isWaiting = false

    func body(content: Content) -> some View {
        content
            .onChange(of: launch) { closed, opened in
                isWaiting = false
                if opened != nil {
                    var history = ReviewHistory.load()
                    history.recordVisit()
                    history.save()
                } else if let closed, !isSearching {
                    isWaiting = ReviewHistory.load().isDue()
                        && ReviewHistory.isGoodMoment(status: closed.status, net: closed.net)
                }
            }
            // Coming back to the app is not a time to ask.
            .onChange(of: scenePhase) { if scenePhase != .active { isWaiting = false } }
            .onChange(of: isSearching) { isWaiting = false }
            .task(id: isWaiting) {
                guard isWaiting else { return }
                // Someone who goes straight on to something else is not interrupted.
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                isWaiting = false
                guard !isShowingSomethingElse else { return }
                var history = ReviewHistory.load()
                history.recordRequest()
                history.save()
                requestReview()
            }
    }

    /// Whether a sheet, menu, alert or webcast covers the list.
    private var isShowingSomethingElse: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
            .contains { $0.presentedViewController != nil }
    }
}
