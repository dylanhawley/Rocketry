//
//  AppSettings.swift
//  Rocketry
//

import Foundation

/// Settings shared between the app and its widgets.
enum AppSettings {
    static let onlyUSLaunchesKey = "onlyUSLaunches"
    static let lastRefreshKey = "lastRefresh"

    static var store: UserDefaults {
        UserDefaults(suiteName: "group.com.dhawley.rocketry") ?? .standard
    }

    /// Whether the list and widgets leave out launches from other countries. On by default.
    static var onlyUSLaunches: Bool {
        store.object(forKey: onlyUSLaunchesKey) as? Bool ?? true
    }

    static var lastRefresh: Date? {
        get { store.object(forKey: lastRefreshKey) as? Date }
        set { store.set(newValue, forKey: lastRefreshKey) }
    }
}
