//
//  AppSettings.swift
//  Rocketry
//

import Foundation

/// Settings shared between the app and its widgets.
enum AppSettings {
    static let listFilterKey = "listFilter"
    static let alertFilterKey = "alertFilter"
    static let alertStarshipKey = "alertStarship"
    static let alertFalconHeavyKey = "alertFalconHeavyReturns"
    private static let viewpointKey = "viewpoint"
    private static let onlyUSLaunchesKey = "onlyUSLaunches"
    static let lastRefreshKey = "lastRefresh"

    static var store: UserDefaults {
        UserDefaults(suiteName: "group.com.dhawley.rocketry") ?? .standard
    }

    /// What the list and widgets show.
    static var listFilter: LaunchFilter {
        if let filter = store.string(forKey: listFilterKey).flatMap(LaunchFilter.init) { return filter }
        // Older versions only had a choice between the United States and the world.
        let isWorldwide = store.object(forKey: onlyUSLaunchesKey) as? Bool == false
        return LaunchFilter(area: isWorldwide ? .worldwide : .unitedStates)
    }

    /// Which launches get a reminder by themselves, or `nil` for none.
    static var alertFilter: LaunchFilter? {
        store.string(forKey: alertFilterKey).flatMap(LaunchFilter.init)
    }

    /// Which launches get a reminder in addition to those of `alertFilter`.
    static var specialLaunches: SpecialLaunches {
        SpecialLaunches(
            starship: store.bool(forKey: alertStarshipKey), falconHeavyReturns: store.bool(forKey: alertFalconHeavyKey))
    }

    /// Whether anything depends on where the user is.
    static var usesLocation: Bool {
        listFilter.area == .nearYou || alertFilter?.area == .nearYou
    }

    /// Where the user was last, while something depends on it.
    static var viewpoint: Viewpoint? {
        get { store.data(forKey: viewpointKey).flatMap { try? JSONDecoder().decode(Viewpoint.self, from: $0) } }
        set { store.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: viewpointKey) }
    }

    /// Moves settings from where older versions kept them.
    static func migrate(from old: UserDefaults = .standard, to store: UserDefaults = AppSettings.store) {
        // The widgets need the Good to Watch limits too.
        for key in [
            "cloudCoverFilterEnabledKey", "maxCloudCoverKey", "visibilityFilterEnabledKey", "minVisibilityKey",
            "precipitationFilterEnabledKey", "maxPrecipitationChanceKey"
        ] where store.object(forKey: key) == nil {
            if let value = old.object(forKey: key) { store.set(value, forKey: key) }
        }
        if store.string(forKey: listFilterKey) == nil, store.object(forKey: onlyUSLaunchesKey) as? Bool == false {
            store.set(LaunchFilter(area: .worldwide).rawValue, forKey: listFilterKey)
        }
    }

    static var lastRefresh: Date? {
        get { store.object(forKey: lastRefreshKey) as? Date }
        set { store.set(newValue, forKey: lastRefreshKey) }
    }
}
