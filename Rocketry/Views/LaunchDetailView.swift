//
//  LaunchDetailView.swift
//  Rocketry
//
//  Created by Dylan Hawley on 11/7/24.
//

import OSLog
import SwiftUI

struct LaunchDetailView: View {
    let launch: Launch
    @State private var detailedLaunch: LaunchDetailed? = nil
    @AppStorage("usePadTimeZone") private var usePadTimeZone: Bool = false
    
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(alignment: .leading) {
                    Text(launch.mission.removingParenthesizedText())
                        .font(.largeTitle)
                        .bold()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                         .shadow(color: .black.opacity(0.4), radius: 2)
                    FormattedDateView(schedule: launch.schedule, timeZone: usePadTimeZone ? launch.timeZone : .current)
                     .shadow(color: .black.opacity(0.4), radius: 2)
                    if launch.net > .now {
                        HStack {
                            if launch.schedule.hasTime {
                                Text("In \(Text(launch.net, style: .relative))")
                                    .monospacedDigit()
                                    .shadow(color: .black.opacity(0.2), radius: 2)
                            }
                            Spacer()
                            ReminderButton(launch: launch)
                        }
                    }
                }
                
                // Launch details
                VStack(alignment: .leading) {
                    MissionDetailsView(launch: launch)
                    if let video = detailedLaunch?.featuredVideo {
                        LivestreamView(source: video)
                    }
                    PadMapView(location: launch.location, visibility: launch.weather?.visibility)
                    launch.weather.map { ConditionsView(weather: $0) }
                    Text("Last updated: \(launch.last_updated.formatted())")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .padding(.top, 16)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding()
        }
        .scrollIndicators(.hidden)
        .background(
            WeatherAnimationView(launch: launch)
            .ignoresSafeArea()
        )
        .task { await fetchVideoURL() }
    }

    private func fetchVideoURL() async {
        do {
            detailedLaunch = try await LaunchDetailed.fetch(code: launch.code)
        } catch {
            Logger(subsystem: "com.dhawley.Rocketry", category: "details")
                .error("Details for \(launch.code): \(error.localizedDescription)")
        }
    }
}

struct CustomLabel: LabelStyle {
    var spacing: Double = 0.0
    
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: spacing) {
            configuration.icon
            configuration.title
        }
    }
}

extension View {
    /// Puts the view on a card that lets the sky show through, dark enough to read white text on.
    func infoCard() -> some View {
        background {
            RoundedRectangle(cornerRadius: 16)
                .fill(.black.opacity(0.4))
                .strokeBorder(.white.opacity(0.15), lineWidth: 0.5)
        }
    }
}

#if DEBUG
#Preview {
    ModelContainerPreview(PreviewSampleData.inMemoryContainer) {
        LaunchDetailView(launch: Launch.sampleLaunches[2])
    }
}
#endif
