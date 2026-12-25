//
//  WeatherScene.swift
//  Rocketry
//

import SwiftUI
import WeatherKit

/// What the weather looks like, apart from the time of day. Amounts are from 0 to 1.
struct WeatherScene: Equatable {
    enum Haze {
        case fog, smoke, dust
    }

    var cloudCover = 0.0
    /// How dark the clouds are, from white to the black of a storm.
    var gloom = 0.0
    var wind = 0.1
    var rain = 0.0
    var snow = 0.0
    var hail = 0.0
    var lightning = 0.0
    var haze = 0.0
    var hazeKind = Haze.fog

    /// A clear sky, which also stands in for a missing forecast.
    static let clear = WeatherScene()

    /// How much the clouds take the color out of the sky.
    var overcast: Double {
        let x = min(max((cloudCover - 0.45) / 0.45, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// The brightness of the sun or stars behind the clouds.
    var clearness: Double {
        (1 - overcast) * (1 - gloom) * (1 - 0.8 * haze)
    }
}

extension WeatherScene {
    /// A forecast means nothing for a launch whose time is not known, such as one that was postponed.
    init(launch: Launch) {
        self = launch.schedule.hasTime ? WeatherScene(weather: launch.weather) : .clear
    }

    init(weather: WeatherModel?) {
        self = weather.map { WeatherScene(condition: $0.condition, cloudCover: $0.cloudCover) } ?? .clear
    }

    init(condition: WeatherCondition, cloudCover: Double) {
        self.cloudCover = cloudCover

        switch condition {
        case .clear, .mostlyClear, .partlyCloudy, .mostlyCloudy, .cloudy, .hot, .frigid:
            break
        case .breezy:
            wind = 0.4
        case .windy:
            wind = 0.8

        case .foggy:
            fill(cloudCover: 0.9)
            haze = 0.95
        case .haze:
            haze = 0.45
        case .smoky:
            haze = 0.85
            hazeKind = .smoke
        case .blowingDust:
            haze = 0.9
            hazeKind = .dust
            wind = 0.9

        case .drizzle, .freezingDrizzle:
            fill(cloudCover: 0.9)
            gloom = 0.35
            rain = 0.25
        case .rain, .freezingRain:
            fill(cloudCover: 0.95)
            gloom = 0.7
            rain = 0.6
        case .heavyRain:
            fill(cloudCover: 1)
            gloom = 0.95
            rain = 1
            haze = 0.2
            wind = 0.4
        case .sunShowers:
            // The sun has to show through, whatever the cloud cover for the whole hour is.
            self.cloudCover = min(max(cloudCover, 0.35), 0.55)
            rain = 0.4

        case .isolatedThunderstorms, .scatteredThunderstorms:
            fill(cloudCover: 0.85)
            gloom = 0.8
            rain = 0.45
            lightning = 0.7
        case .thunderstorms:
            fill(cloudCover: 1)
            gloom = 1
            rain = 0.8
            lightning = 1
            wind = 0.4
        case .strongStorms:
            fill(cloudCover: 1)
            gloom = 1
            rain = 1
            lightning = 1
            wind = 0.8
        case .tropicalStorm, .hurricane:
            fill(cloudCover: 1)
            gloom = 1
            rain = 1
            haze = 0.25
            wind = condition == .hurricane ? 1.4 : 1

        case .flurries:
            fill(cloudCover: 0.8)
            snow = 0.3
        case .sunFlurries:
            self.cloudCover = min(max(cloudCover, 0.35), 0.55)
            snow = 0.3
        case .snow:
            fill(cloudCover: 0.95)
            gloom = 0.1
            snow = 0.5
        case .heavySnow:
            fill(cloudCover: 1)
            gloom = 0.2
            snow = 0.75
            haze = 0.3
        case .blowingSnow:
            fill(cloudCover: 0.9)
            snow = 0.65
            haze = 0.35
            wind = 1
        case .blizzard:
            fill(cloudCover: 1)
            gloom = 0.25
            snow = 1
            haze = 0.6
            wind = 1.4

        case .sleet, .wintryMix:
            fill(cloudCover: 0.95)
            gloom = 0.45
            rain = 0.35
            snow = 0.45
        case .hail:
            fill(cloudCover: 1)
            gloom = 0.8
            rain = 0.3
            hail = 1
            wind = 0.4

        @unknown default:
            break
        }
    }

    /// Raises the cloud cover to what the condition needs. Rain does not fall from a clear sky.
    private mutating func fill(cloudCover minimum: Double) {
        cloudCover = max(cloudCover, minimum)
    }
}

// MARK: - Colors

/// The red, green and blue of a color, which can be blended.
typealias RGB = SIMD3<Double>

extension Color {
    init(_ rgb: RGB) {
        self.init(.sRGB, red: rgb.x, green: rgb.y, blue: rgb.z)
    }
}

/// A color at each stage of the day.
struct DayColors {
    let night: RGB
    let sunrise: RGB
    let day: RGB
    let sunset: RGB
}

/// The colors of the sky and clouds for a scene at a time of day.
struct WeatherPalette {
    let skyTop: RGB
    let skyMiddle: RGB
    let skyBottom: RGB
    let cloudLight: RGB
    let cloudShade: RGB
    let sun: RGB
    let haze: RGB

    init(scene: WeatherScene, solarDay: SolarDay) {
        func blend(clear: DayColors, overcast: DayColors, storm: DayColors) -> RGB {
            let calm = mix(solarDay.color(clear), solarDay.color(overcast), amount: scene.overcast)
            return mix(calm, solarDay.color(storm), amount: scene.gloom)
        }

        skyTop = blend(
            clear: DayColors(night: [0.02, 0.03, 0.10], sunrise: [0.20, 0.27, 0.47], day: [0.14, 0.35, 0.65], sunset: [0.20, 0.25, 0.46]),
            overcast: DayColors(night: [0.08, 0.10, 0.15], sunrise: [0.27, 0.30, 0.40], day: [0.32, 0.39, 0.48], sunset: [0.27, 0.28, 0.38]),
            storm: DayColors(night: [0.05, 0.06, 0.10], sunrise: [0.13, 0.14, 0.21], day: [0.13, 0.16, 0.22], sunset: [0.13, 0.13, 0.20])
        )
        skyMiddle = blend(
            clear: DayColors(night: [0.06, 0.09, 0.21], sunrise: [0.52, 0.44, 0.57], day: [0.28, 0.52, 0.79], sunset: [0.52, 0.42, 0.54]),
            overcast: DayColors(night: [0.13, 0.16, 0.22], sunrise: [0.42, 0.42, 0.50], day: [0.43, 0.51, 0.60], sunset: [0.42, 0.40, 0.48]),
            storm: DayColors(night: [0.08, 0.09, 0.14], sunrise: [0.21, 0.22, 0.30], day: [0.22, 0.26, 0.33], sunset: [0.21, 0.21, 0.28])
        )
        skyBottom = blend(
            clear: DayColors(night: [0.13, 0.17, 0.33], sunrise: [0.86, 0.60, 0.52], day: [0.44, 0.65, 0.85], sunset: [0.86, 0.56, 0.41]),
            overcast: DayColors(night: [0.18, 0.21, 0.27], sunrise: [0.56, 0.50, 0.53], day: [0.50, 0.57, 0.65], sunset: [0.56, 0.48, 0.48]),
            storm: DayColors(night: [0.11, 0.13, 0.18], sunrise: [0.30, 0.29, 0.35], day: [0.31, 0.35, 0.42], sunset: [0.30, 0.27, 0.32])
        )
        cloudLight = blend(
            clear: DayColors(night: [0.36, 0.40, 0.54], sunrise: [1.00, 0.82, 0.76], day: [0.96, 0.97, 0.99], sunset: [1.00, 0.80, 0.68]),
            overcast: DayColors(night: [0.34, 0.38, 0.47], sunrise: [0.66, 0.62, 0.68], day: [0.72, 0.77, 0.83], sunset: [0.66, 0.59, 0.63]),
            storm: DayColors(night: [0.22, 0.25, 0.33], sunrise: [0.38, 0.38, 0.46], day: [0.46, 0.50, 0.57], sunset: [0.38, 0.36, 0.43])
        )
        cloudShade = blend(
            clear: DayColors(night: [0.14, 0.16, 0.27], sunrise: [0.47, 0.42, 0.56], day: [0.58, 0.67, 0.79], sunset: [0.48, 0.40, 0.54]),
            overcast: DayColors(night: [0.13, 0.15, 0.21], sunrise: [0.36, 0.36, 0.45], day: [0.42, 0.48, 0.56], sunset: [0.36, 0.34, 0.43]),
            storm: DayColors(night: [0.07, 0.08, 0.13], sunrise: [0.15, 0.16, 0.23], day: [0.19, 0.23, 0.29], sunset: [0.15, 0.15, 0.21])
        )
        sun = solarDay.color(
            DayColors(night: [1.00, 0.66, 0.40], sunrise: [1.00, 0.74, 0.52], day: [1.00, 0.94, 0.80], sunset: [1.00, 0.70, 0.42]))

        let hazeColors = switch scene.hazeKind {
        case .fog:
            DayColors(night: [0.22, 0.25, 0.31], sunrise: [0.60, 0.56, 0.62], day: [0.64, 0.69, 0.74], sunset: [0.60, 0.54, 0.57])
        case .smoke:
            DayColors(night: [0.18, 0.17, 0.18], sunrise: [0.52, 0.42, 0.40], day: [0.56, 0.52, 0.48], sunset: [0.52, 0.40, 0.35])
        case .dust:
            DayColors(night: [0.24, 0.19, 0.16], sunrise: [0.62, 0.45, 0.36], day: [0.70, 0.55, 0.38], sunset: [0.62, 0.43, 0.31])
        }
        haze = mix(solarDay.color(hazeColors), skyMiddle, amount: scene.gloom * 0.5)
    }
}

func mix(_ first: RGB, _ second: RGB, amount: Double) -> RGB {
    first + (second - first) * amount
}
