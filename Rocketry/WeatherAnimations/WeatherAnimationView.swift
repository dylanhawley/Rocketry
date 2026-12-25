//
//  WeatherAnimationView.swift
//  Rocketry
//
//  Created by Dylan Hawley on 11/27/24.
//

import SwiftUI
import CoreLocation
import WeatherKit

/// The sky at launch time, with moving clouds, rain, snow and lightning to match the forecast.
struct WeatherAnimationView: View {
    /// The sky is plain and still without one.
    let solarDay: SolarDay?
    let scene: WeatherScene
    /// Gives each launch clouds of its own. A launch looks the same in the list and on its page.
    var seed = 0.0
    /// Fits the sun and clouds to a list row.
    var isCompact = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDimFlashingLights) private var dimFlashingLights

    /// The shader works with small numbers, so time counts from when the app started.
    private static let start = Date.now

    var body: some View {
        ZStack {
            SkyView(solarDay: solarDay, scene: scene, isCompact: isCompact)
            if let solarDay {
                if solarDay.isNight && scene.clearness > 0.05 {
                    StarsView(seed: seed, isCompact: isCompact).opacity(scene.clearness)
                }
                // The shader draws only what moves. A clear night has nothing but stars.
                if solarDay.isSunUp || scene != .clear {
                    weather(on: solarDay)
                }
            }
        }
    }

    private func weather(on solarDay: SolarDay) -> some View {
        // Only the time changes from frame to frame, so the rest is worked out once.
        let palette = WeatherPalette(scene: scene, solarDay: solarDay)
        let noise = Image(decorative: "noise")

        return GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: frameInterval, paused: reduceMotion)) { timeline in
                Rectangle()
                    .colorEffect(shader(
                        size: proxy.size, time: timeline.date.timeIntervalSince(Self.start),
                        solarDay: solarDay, palette: palette, noise: noise))
            }
        }
        .accessibilityHidden(true)
    }

    /// Clouds drift slowly enough for half the frame rate that rain needs.
    /// In a clear sky only the sun's rays change, too slowly to see the steps.
    private var frameInterval: Double {
        if scene.rain + scene.snow + scene.hail > 0 { return 1.0 / 60 }
        return scene.cloudCover + scene.haze > 0 ? 1.0 / 30 : 1.0 / 10
    }

    private func shader(size: CGSize, time: Double, solarDay: SolarDay, palette: WeatherPalette, noise: Image) -> Shader {
        let sun = sunPosition(on: solarDay, in: size)
        let canFlash = !reduceMotion && !dimFlashingLights

        return ShaderLibrary.weather(
            .float2(size),
            .float(time.truncatingRemainder(dividingBy: 1800)),
            .float(seed),
            .float4(Double(sun.x), Double(sun.y), solarDay.isSunUp ? scene.clearness : 0, isCompact ? 150 : 250),
            .float(sunLimit(at: sun.y / size.height)),
            .color(Color(palette.sun)),
            .float4(scene.cloudCover, 0.95, scene.wind, 0.75 + 0.45 * scene.overcast),
            .color(Color(palette.cloudLight)),
            .color(Color(palette.cloudShade)),
            .float4(scene.rain, scene.snow, scene.hail, canFlash ? scene.lightning : 0),
            .color(Color(palette.haze)),
            .float(scene.haze),
            .float(isCompact ? 0.6 : 1),
            .image(noise)
        )
    }

    /// The sun moves to the right during the day, on the right side so that it stays clear of the title.
    ///
    /// Its height is the real one. The top edge is 36 degrees up, so a summer noon shows only the glow.
    private func sunPosition(on solarDay: SolarDay, in size: CGSize) -> CGPoint {
        let height = min(max(solarDay.sunAltitude / 36, 0), 1.3)
        return CGPoint(
            x: size.width * (isCompact ? 0.76 + 0.10 * solarDay.sunProgress : 0.58 + 0.32 * solarDay.sunProgress),
            y: size.height * (isCompact ? 0.50 - 0.50 * height : 0.48 - 0.48 * height)
        )
    }

    /// The most the sun may cover the sky. It is a soft glow behind the title and date of a launch's page, so that they stay readable.
    private func sunLimit(at y: Double) -> Double {
        guard !isCompact else { return 1 }
        // The text is between 0.03 and 0.23 of the height, and the sun reaches about 0.05 around its center.
        let distance = max(-0.01 - y, y - 0.28, 0)
        return min(0.32 + distance * 15, 1)
    }
}

extension WeatherAnimationView {
    init(launch: Launch, isCompact: Bool = false) {
        self.init(
            solarDay: SolarDay(launch: launch),
            scene: WeatherScene(weather: launch.weather),
            seed: Double(launch.code.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 1000 }) / 100,
            isCompact: isCompact
        )
    }
}

#if DEBUG
/// Every condition, by day and by night.
#Preview {
    let coordinate = CLLocationCoordinate2D(latitude: 28.56, longitude: -80.58)
    let timeZone = TimeZone(identifier: "America/New_York")!
    let noon = Date(timeIntervalSince1970: 1_798_218_000)

    ScrollView {
        LazyVGrid(columns: [GridItem(), GridItem()]) {
            ForEach(WeatherCondition.allCases, id: \.self) { condition in
                ForEach([0.0, 12], id: \.self) { hours in
                    WeatherAnimationView(
                        solarDay: SolarDay(date: noon + hours * 3600, coordinate: coordinate, timeZone: timeZone),
                        scene: WeatherScene(condition: condition, cloudCover: 0.4),
                        isCompact: true
                    )
                    .frame(height: 120)
                    .overlay { Text(condition.description).foregroundStyle(.white) }
                    .clipShape(.rect(cornerRadius: 15))
                }
            }
        }
        .padding()
    }
}
#endif
