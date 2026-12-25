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

    var isNight: Bool { time < dawn || time > dusk }
    var isSunUp: Bool { time >= sunrise && time <= sunset }

    init(date: Date, coordinate: CLLocationCoordinate2D, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        func fraction(_ date: Date) -> Double {
            date.timeIntervalSince(calendar.startOfDay(for: date)) / (24 * 60 * 60)
        }

        time = fraction(date)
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

    /// How far the sun is on its way from sunrise, at 0, to sunset, at 1.
    var sunProgress: Double {
        guard sunset > sunrise else { return 0.5 }
        return min(max((time - sunrise) / (sunset - sunrise), 0), 1)
    }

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
    let solarDay: SolarDay
    var scene = WeatherScene.clear
    /// Uses a lighter night sky, which sets list rows apart from the black background.
    var isCompact = false

    var body: some View {
        LinearGradient(colors: colors.map { Color($0) }, startPoint: .top, endPoint: .bottom)
    }

    private var colors: [RGB] {
        let palette = WeatherPalette(scene: scene, solarDay: solarDay)
        let colors = [palette.skyTop, palette.skyMiddle, palette.skyBottom]
        guard isCompact && solarDay.isNight else { return colors }
        return colors.map { simd_max($0, [0.11, 0.12, 0.20]) }
    }
}

extension SkyView {
    init(launch: Launch, isCompact: Bool = false) {
        self.init(
            solarDay: SolarDay(date: launch.net, coordinate: launch.location.coordinate, timeZone: launch.timeZone),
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
