//
//  SkyView.swift
//  Rocketry
//
//  Created by Dylan Hawley on 10/21/24.
//

import SwiftUI
import CoreLocation
import Solar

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

    /// Blends the colors of the stages to get the one for the time of launch.
    func color(night: Color, sunrise: Color, day: Color, sunset: Color) -> Color {
        let stops: [Gradient.Stop] = [
            .init(color: night, location: 0),
            .init(color: night, location: dawn),
            .init(color: sunrise, location: self.sunrise),
            .init(color: day, location: dayStart),
            .init(color: day, location: dayEnd),
            .init(color: sunset, location: self.sunset),
            .init(color: night, location: dusk),
            .init(color: night, location: 1)
        ]
        return stops.interpolated(amount: time)
    }
}

struct SkyView: View {
    let solarDay: SolarDay
    /// Uses a lighter night sky, which sets list rows apart from the black background.
    var isCompact = false

    var body: some View {
        LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    private var colors: [Color] {
        if isCompact && solarDay.isNight {
            return [
                Color(red: 0.1294, green: 0.1333, blue: 0.2275),
                Color(red: 0.1529, green: 0.1725, blue: 0.2627)
            ]
        }
        return [
            solarDay.color(night: .midnightStart, sunrise: .sunriseStart, day: .sunnyDayStart, sunset: .sunsetStart),
            solarDay.color(night: .midnightEnd, sunrise: .sunriseEnd, day: .sunnyDayEnd, sunset: .sunsetEnd)
        ]
    }
}

extension SkyView {
    init(launch: Launch, isCompact: Bool = false) {
        self.init(
            solarDay: SolarDay(date: launch.net, coordinate: launch.location.coordinate, timeZone: launch.timeZone),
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
