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
                Text(launch.location.localityAndAdministrativeArea).skyTinted()
                Text(launch.launch_service_provider).skyTinted()
                Spacer()
                FormattedDateView(
                    schedule: launch.schedule, timeZone: usePadTimeZone ? launch.timeZone : .current,
                    isDateSkyTinted: true)
            }
            .font(.system(size: 14, weight: .medium))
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
    var isDateSkyTinted = false

    var body: some View {
        HStack {
            if isDateSkyTinted {
                Text(schedule.dateText(in: timeZone)).skyTinted()
            } else {
                Text(schedule.dateText(in: timeZone))
            }
            Spacer()
            let timeString = schedule.timeText(in: timeZone)
            let shadow = Color.black.opacity(isDateSkyTinted ? 0.5 : 0)
            if schedule.hasTime, let amPmRange = timeString.range(of: "AM") ?? timeString.range(of: "PM") {
                let amPm = Text(timeString[amPmRange.lowerBound...]).font(.system(size: 12))
                Text("\(String(timeString[..<amPmRange.lowerBound]))\(amPm)").shadow(color: shadow, radius: 2)
            } else {
                Text(timeString).shadow(color: shadow, radius: 2)
            }
        }
    }
}

private extension Text {
    /// Brightens the sky behind the text instead of covering it, like the secondary text in Apple Weather.
    /// It turns pale blue on a blue sky and gray on a dark one.
    func skyTinted() -> some View {
        foregroundStyle(Color(red: 235 / 255, green: 235 / 255, blue: 245 / 255).opacity(0.6))
            .blendMode(.plusLighter)
            // A shadow would be brightened away with the text, so this blurred copy darkens the sky instead.
            .background { foregroundStyle(.black.opacity(0.5)).blur(radius: 2).accessibilityHidden(true) }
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
