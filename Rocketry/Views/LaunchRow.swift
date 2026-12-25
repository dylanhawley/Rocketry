//
//  LaunchRow.swift
//  Rocketry
//
//  Created by Dylan Hawley on 8/27/24.
//

import SwiftUI

struct LaunchRow: View {
    var launch: Launch
    @AppStorage("usePadTimeZone") private var usePadTimeZone: Bool = false
    private let viewingPreferences = ViewingPreferences()

    var shouldUseOverlayBlendMode: Bool {
        guard let weather = launch.weather else { return false }
        return !weather.isDaylight || weather.cloudCover < 0.375
    }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text(launch.mission.removingParenthesizedText())
                    .font(.system(size: 18, weight: .semibold))
                    .shadow(color: .black.opacity(0.7), radius: 2)
                    .minimumScaleFactor(0.8)
                Spacer()
                if viewingPreferences.isGoodToWatch(launch.weather) {
                    Image(systemName: "eye.fill")
                        .imageScale(.small)
                        .accessibilityLabel("Good viewing conditions")
                }
            }
            Group {
                Text(launch.location.localityAndAdministrativeArea)
                Text(launch.launch_service_provider)
                Spacer()
                FormattedDateView(schedule: launch.schedule, timeZone: usePadTimeZone ? launch.timeZone : .current)
            }
            .font(.system(size: 14, weight: .medium))
            .shadow(color: .black.opacity(0.5), radius: 2)
            .opacity(shouldUseOverlayBlendMode ? 0.8 : 1)
        }
        .lineLimit(1)
        .padding()
        .frame(height: 120)
        .background(WeatherAnimationView(launch: launch, isCompact: true))
        .cornerRadius(15)
    }
}

struct FormattedDateView: View {
    let schedule: LaunchSchedule
    let timeZone: TimeZone

    var body: some View {
        HStack {
            Text(schedule.dateText(in: timeZone))
            Spacer()
            let timeString = schedule.timeText(in: timeZone)
            if schedule.hasTime, let amPmRange = timeString.range(of: "AM") ?? timeString.range(of: "PM") {
                let amPm = Text(timeString[amPmRange.lowerBound...]).font(.system(size: 12))
                Text("\(String(timeString[..<amPmRange.lowerBound]))\(amPm)")
            } else {
                Text(timeString)
            }
        }
    }
}

#if DEBUG
#Preview {
    ModelContainerPreview(PreviewSampleData.inMemoryContainer) {
        VStack {
            ForEach(Launch.sampleLaunches.prefix(1), id: \.code) { launch in
                LaunchRow(launch: launch)
            }
        }
        .padding()
        .frame(minWidth: 300, alignment: .leading)
    }
}
#endif
