//
//  UserLocation.swift
//  Rocketry
//

import CoreLocation
import OSLog
import SwiftUI

/// Finds out roughly where the user is, for launches near them.
///
/// It only looks while something depends on it. For alerts about launches near the user it also notices,
/// if they allow it, when they move to another area while the app is closed. The place is kept on the
/// phone, so that the list and reminders work offline, and it is forgotten when nothing needs it.
@MainActor
@Observable
final class UserLocation: NSObject {
    static let shared = UserLocation()
    /// Smaller moves are ignored, since they hardly change what can be seen.
    private static let minMove: CLLocationDistance = 15_000

    private(set) var viewpoint = AppSettings.viewpoint
    private(set) var isDenied = false
    /// Whether the app is told about moves while it is closed.
    private(set) var isAlwaysAllowed = false

    private let manager = CLLocationManager()
    private let logger = Logger(subsystem: "com.dhawley.Rocketry", category: "location")

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
    }

    /// Looks again where the user is, and asks for permission the first time.
    func update() {
        isAlwaysAllowed = manager.authorizationStatus == .authorizedAlways
        followMoves()
        guard AppSettings.usesLocation else { return set(nil) }
        switch manager.authorizationStatus {
        case .notDetermined:
            isDenied = false
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            isDenied = true
            set(nil)
        default:
            isDenied = false
            // iOS asks about this once, and only while the app is open.
            if Self.alertsFollowUser, !isAlwaysAllowed, UIApplication.shared.applicationState == .active {
                manager.requestAlwaysAuthorization()
            }
            manager.requestLocation()
        }
    }

    private static var alertsFollowUser: Bool { AppSettings.alertFilter?.area == .nearYou }

    /// Has iOS tell the app about moves of roughly a mile or more, and start it for that if needed.
    ///
    /// This uses little power, and also works with an approximate location. It has to be asked for again
    /// each time the app starts.
    private func followMoves() {
        guard CLLocationManager.significantLocationChangeMonitoringAvailable() else { return }
        if Self.alertsFollowUser, isAlwaysAllowed {
            manager.startMonitoringSignificantLocationChanges()
        } else {
            manager.stopMonitoringSignificantLocationChanges()
        }
    }

    private func set(_ newValue: Viewpoint?) {
        guard newValue != viewpoint else { return }
        viewpoint = newValue
        AppSettings.viewpoint = newValue
        Task { await BackgroundRefresh.moved() }
    }

    private func moved(to coordinate: CLLocationCoordinate2D) {
        guard AppSettings.usesLocation else { return }
        if let viewpoint, viewpoint.distance(to: coordinate) < Self.minMove { return }
        set(Viewpoint(coordinate))
    }
}

/// Core Location calls its delegate on the thread that made the manager, which is the main thread.
extension UserLocation: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let isDecided = manager.authorizationStatus != .notDetermined
        MainActor.assumeIsolated {
            // It is also called at the start, when nobody has asked for anything yet.
            if isDecided { update() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        MainActor.assumeIsolated { moved(to: coordinate) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // The last known place stays in use.
        let message = error.localizedDescription
        MainActor.assumeIsolated { logger.error("No location: \(message)") }
    }
}
