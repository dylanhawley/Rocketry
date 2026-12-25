//
//  SkyView.swift
//  Rocketry
//
//  Created by Dylan Hawley on 10/21/24.
//

import SwiftUI
import CoreLocation
import Solar
import simd

/// The stages of daylight on the day of a launch, as fractions of the day from 0 to 1, in ascending order.
struct SolarDay {
    let time: Double
    let dawn: Double
    let sunrise: Double
    let dayStart: Double
    let dayEnd: Double
    let sunset: Double
    let dusk: Double
    /// How high the sun is above the horizon, in degrees.
    let sunAltitude: Double

    var isNight: Bool { time < dawn || time > dusk }
    var isSunUp: Bool { time >= sunrise && time <= sunset }

    /// Returns `nil` for a launch whose time is not known, since it could be day or night.
    init?(launch: Launch) {
        guard launch.schedule.hasTime else { return nil }
        self.init(date: launch.net, coordinate: launch.location.coordinate, timeZone: launch.timeZone)
    }

    init(date: Date, coordinate: CLLocationCoordinate2D, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        func fraction(_ date: Date) -> Double {
            date.timeIntervalSince(calendar.startOfDay(for: date)) / (24 * 60 * 60)
        }

        time = fraction(date)
        sunAltitude = Self.sunAltitude(at: date, coordinate: coordinate)
        let solar = Solar(for: date, coordinate: coordinate)

        guard let sunrise = solar?.sunrise.map(fraction), let sunset = solar?.sunset.map(fraction) else {
            // Near the poles the sun can stay up, or down, all day.
            let isNorthernSummer = (4...9).contains(calendar.component(.month, from: date))
            let isSunUp = isNorthernSummer == (coordinate.latitude >= 0)
            let start: Double = isSunUp ? 0 : 1
            dawn = start
            self.sunrise = start
            dayStart = start
            dayEnd = 1
            self.sunset = 1
            dusk = 1
            return
        }

        let hour = 1.0 / 24
        self.sunrise = sunrise
        self.sunset = max(sunset, sunrise)
        let noon = (self.sunrise + self.sunset) / 2
        dayStart = min(sunrise + hour, noon)
        dayEnd = max(self.sunset - hour, noon)

        // Far north in summer it never gets fully dark, or only after midnight.
        let dawn = solar?.astronomicalSunrise.map(fraction) ?? 0
        let dusk = solar?.astronomicalSunset.map(fraction) ?? 1
        self.dawn = dawn <= sunrise ? dawn : 0
        self.dusk = dusk >= self.sunset ? dusk : 1
    }

    /// The low-precision formula of the Astronomical Almanac, good to a small fraction of a degree.
    private static func sunAltitude(at date: Date, coordinate: CLLocationCoordinate2D) -> Double {
        let radians = Double.pi / 180
        // Days since noon UTC on January 1, 2000.
        let days = (date.timeIntervalSince1970 - 946_728_000) / 86_400
        let anomaly = (357.528 + 0.9856003 * days) * radians
        let longitude = (280.460 + 0.9856474 * days + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly)) * radians
        let tilt = (23.439 - 0.0000004 * days) * radians
        let rightAscension = atan2(cos(tilt) * sin(longitude), cos(longitude))
        let declination = asin(sin(tilt) * sin(longitude))
        let siderealTime = (280.46062 + 360.98564737 * days + coordinate.longitude) * radians
        let latitude = coordinate.latitude * radians
        let altitude = asin(
            sin(latitude) * sin(declination)
                + cos(latitude) * cos(declination) * cos(siderealTime - rightAscension))
        return altitude / radians
    }

    /// How far the sun is on its way from sunrise, at 0, to sunset, at 1.
    var sunProgress: Double {
        guard sunset > sunrise else { return 0.5 }
        return min(max((time - sunrise) / (sunset - sunrise), 0), 1)
    }

    /// How far up the sky the sun is drawn, from the horizon at 0 to the top edge at 1. The top edge is 36 degrees up.
    var sunHeight: Double { min(max(sunAltitude / 36, 0), 1.3) }

    /// Blends the colors of the stages to get the one for the time of launch.
    func color(_ colors: DayColors) -> RGB {
        let stops: [(time: Double, color: RGB)] = [
            (0, colors.night),
            (dawn, colors.night),
            (sunrise, colors.sunrise),
            (dayStart, colors.day),
            (dayEnd, colors.day),
            (sunset, colors.sunset),
            (dusk, colors.night),
            (1, colors.night)
        ]
        guard let next = stops.firstIndex(where: { $0.time >= time }), next > 0 else { return stops[0].color }
        let (start, end) = (stops[next - 1], stops[next])
        guard end.time > start.time else { return end.color }
        return mix(start.color, end.color, amount: (time - start.time) / (end.time - start.time))
    }
}

struct SkyView: View {
    /// Without one, the sky is a plain dark color, like a city that is still loading in Apple Weather.
    let solarDay: SolarDay?
    var scene = WeatherScene.clear
    /// Uses a lighter night sky, which sets list rows apart from the black background.
    var isCompact = false

    var body: some View {
        if let solarDay {
            LinearGradient(colors: colors(for: solarDay).map { Color($0) }, startPoint: .top, endPoint: .bottom)
        } else {
            Color(RGB(0.114, 0.125, 0.161))
        }
    }

    private func colors(for solarDay: SolarDay) -> [RGB] {
        let palette = WeatherPalette(scene: scene, solarDay: solarDay)
        let colors = [palette.skyTop, palette.skyMiddle, palette.skyBottom]
        guard isCompact && solarDay.isNight else { return colors }
        return colors.map { simd_max($0, [0.11, 0.12, 0.20]) }
    }
}

extension Launch {
    /// Gives each launch clouds of its own, which are the same everywhere it is shown.
    var weatherSeed: Double {
        Double(code.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 1000 }) / 100
    }
}

extension SkyView {
    init(launch: Launch, isCompact: Bool = false) {
        self.init(
            solarDay: SolarDay(launch: launch),
            scene: WeatherScene(weather: launch.weather),
            isCompact: isCompact
        )
    }
}

#Preview {
    SkyView(solarDay: SolarDay(
        date: Date(timeIntervalSinceNow: 1*60*60),
        coordinate: CLLocationCoordinate2D(latitude: 43, longitude: -76),
        timeZone: TimeZone(identifier: "America/New_York")!
    ))
}
