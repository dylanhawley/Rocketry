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
    @AppStorage("cloudCoverFilterEnabledKey") private var cloudCoverFilterEnabled: Bool = true
    @AppStorage("maxCloudCoverKey") private var maxCloudCover: Double = 25
    @AppStorage("visibilityFilterEnabledKey") private var visibilityFilterEnabled: Bool = true
    @AppStorage("minVisibilityKey") private var minVisibility: Double = 13
    @AppStorage("precipitationFilterEnabledKey") private var precipitationFilterEnabled: Bool = true
    @AppStorage("maxPrecipitationChanceKey") private var maxPrecipitationChance: Double = 5

    func isGoodToWatch(_ weather: WeatherModel?) -> Bool {
        guard let weather else { return false }
        let thresholds = ViewingThresholds(
            maxCloudCover: cloudCoverFilterEnabled ? maxCloudCover : nil,
            minVisibility: visibilityFilterEnabled ? minVisibility : nil,
            maxPrecipitationChance: precipitationFilterEnabled ? maxPrecipitationChance : nil
        )
        return thresholds.allows(
            cloudCover: weather.cloudCover,
            visibility: weather.visibility,
            precipitationChance: weather.precipitationChance
        )
    }
}
