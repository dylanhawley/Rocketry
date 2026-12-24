//
//  WeatherAnimationView.swift
//  Rocketry
//
//  Created by Dylan Hawley on 11/27/24.
//

import SwiftUI

struct WeatherAnimationView: View {
    private let solarDay: SolarDay
    private let weather: WeatherModel?
    private let isCompact: Bool

    init(launch: Launch, isCompact: Bool = false) {
        self.solarDay = SolarDay(date: launch.net, coordinate: launch.location.coordinate, timeZone: launch.timeZone)
        self.weather = launch.weather
        self.isCompact = isCompact
    }

    var body: some View {
        ZStack {
            SkyView(solarDay: solarDay, isCompact: isCompact)
            if let weather, weather.isOvercast {
                weather.overcastColor
            } else if solarDay.isSunUp {
                SunView(progress: solarDay.time)
            }
            if solarDay.isNight { StarsView() }
            if let weather {
                // Around dawn and dusk the forecast can call it night a little longer than the sun does.
                let isDarkOvercast = weather.isOvercast && !weather.isDaylight
                let tint = isDarkOvercast ? Color.darkCloudStart : solarDay.color(
                    night: .darkCloudStart, sunrise: .sunriseCloudStart, day: .lightCloudStart, sunset: .sunsetCloudStart)
                CloudsView(thickness: weather.cloudThickness, topTint: tint, bottomTint: tint)
                    .id(weather.cloudThickness)

                if weather.isDaylight {
                    switch weather.cloudThickness {
                    case .regular, .thick, .ultra:
                        Color.black.opacity(0.15)
                    case .light:
                        Color.black.opacity(0.1)
                    default:
                        EmptyView()
                    }
                }
            }
        }
    }
}
