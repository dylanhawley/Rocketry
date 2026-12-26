//
//  ViewingPreferences.swift
//  Rocketry
//
//  Created by Dylan Hawley on 12/29/24.
//

import SwiftUI

/// The user's "Good to Watch" thresholds.
struct ViewingThresholds: Equatable {
    static let metersPerMile = 1609.344

    /// Maximum cloud cover in percent, or `nil` when the filter is off.
    var maxCloudCover: Double? = 25
    /// Minimum visibility in miles, or `nil` when the filter is off.
    var minVisibility: Double? = 13
    /// Maximum precipitation chance in percent, or `nil` when the filter is off.
    var maxPrecipitationChance: Double? = 5

    /// The user's thresholds, for code outside of views.
    static var current: ViewingThresholds {
        let store = AppSettings.store
        func value(_ key: String, enabledKey: String, default defaultValue: Double) -> Double? {
            guard store.object(forKey: enabledKey) as? Bool ?? true else { return nil }
            return store.object(forKey: key) as? Double ?? defaultValue
        }
        return ViewingThresholds(
            maxCloudCover: value("maxCloudCoverKey", enabledKey: "cloudCoverFilterEnabledKey", default: 25),
            minVisibility: value("minVisibilityKey", enabledKey: "visibilityFilterEnabledKey", default: 13),
            maxPrecipitationChance: value("maxPrecipitationChanceKey", enabledKey: "precipitationFilterEnabledKey", default: 5)
        )
    }

    func allows(_ weather: WeatherModel) -> Bool {
        allows(
            cloudCover: weather.cloudCover,
            visibility: weather.visibility,
            precipitationChance: weather.precipitationChance)
    }

    /// - Parameters:
    ///   - cloudCover: Fraction from 0 to 1.
    ///   - visibility: Distance in meters.
    ///   - precipitationChance: Fraction from 0 to 1.
    func allows(cloudCover: Double, visibility: Double, precipitationChance: Double) -> Bool {
        if let maxCloudCover, cloudCover > maxCloudCover / 100 { return false }
        if let minVisibility, visibility < minVisibility * Self.metersPerMile { return false }
        if let maxPrecipitationChance, precipitationChance > maxPrecipitationChance / 100 { return false }
        return true
    }
}

/// Reads the thresholds from user defaults and updates the enclosing view when they change.
struct ViewingPreferences: DynamicProperty {
    @AppStorage("cloudCoverFilterEnabledKey", store: AppSettings.store) private var cloudCoverFilterEnabled: Bool = true
    @AppStorage("maxCloudCoverKey", store: AppSettings.store) private var maxCloudCover: Double = 25
    @AppStorage("visibilityFilterEnabledKey", store: AppSettings.store) private var visibilityFilterEnabled: Bool = true
    @AppStorage("minVisibilityKey", store: AppSettings.store) private var minVisibility: Double = 13
    @AppStorage("precipitationFilterEnabledKey", store: AppSettings.store) private var precipitationFilterEnabled: Bool = true
    @AppStorage("maxPrecipitationChanceKey", store: AppSettings.store) private var maxPrecipitationChance: Double = 5

    var thresholds: ViewingThresholds {
        ViewingThresholds(
            maxCloudCover: cloudCoverFilterEnabled ? maxCloudCover : nil,
            minVisibility: visibilityFilterEnabled ? minVisibility : nil,
            maxPrecipitationChance: precipitationFilterEnabled ? maxPrecipitationChance : nil
        )
    }

    func isGoodToWatch(_ weather: WeatherModel?) -> Bool {
        weather.map(thresholds.allows) ?? false
    }
}
