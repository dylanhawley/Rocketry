//
//  LiveLaunchRow.swift
//  Rocketry
//

import SwiftUI

/// A bigger list row for a launch whose webcast is on air.
struct LiveLaunchRow: View {
    static let height: CGFloat = 204

    let launch: Launch
    @State private var photo: LaunchPhoto?

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text(launch.mission.removingParenthesizedText())
                    .font(.system(size: 18, weight: .semibold))
                    .shadow(color: .black.opacity(0.7), radius: 2)
                    .minimumScaleFactor(0.8)
                Spacer()
                ReminderBell(launch: launch)
            }
            Group {
                Text(launch.location.localityAndAdministrativeArea)
                Text(launch.launch_service_provider)
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white.opacity(0.85))
            .shadow(color: .black.opacity(0.5), radius: 2)
            Spacer()
            HStack(spacing: 8) {
                LiveBadge()
                TimelineView(.periodic(from: MissionClock.timelineStart(for: launch.net), by: 1)) { timeline in
                    Text(status(at: timeline.date)).monospacedDigit()
                }
                .font(.system(size: 15, weight: .semibold))
                .shadow(color: .black.opacity(0.7), radius: 3)
            }
            .frame(height: 36)
            // The watch button goes here, on top of the row's link.
            .padding(.trailing, 100)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .frame(height: Self.height)
        .background { background }
        .clipShape(.rect(cornerRadius: 15))
        .task(id: LaunchDetails.shared[launch]?.image?.image_url) {
            guard let details = LaunchDetails.shared[launch] else { return }
            photo = await LaunchPhoto.load(for: details)
        }
        .animation(.easeInOut, value: photo)
    }

    private func status(at date: Date) -> String {
        if launch.status == .hold { return "On hold" }
        let time = MissionClock.text(from: date, to: launch.net)
        return MissionClock.isCountingDown(at: date, to: launch.net) ? "Liftoff in \(time)" : "T+\(time)"
    }

    private var background: some View {
        WeatherAnimationView(launch: launch, isCompact: true)
            .overlay {
                // The lettering on a thumbnail would run into the text, so a row does without one.
                if let photo, !photo.isThumbnail {
                    GeometryReader { proxy in
                        // On the right side, clear of the countdown.
                        Color.clear
                            .overlay { Image(uiImage: photo.image).resizable().scaledToFill() }
                            .clipped()
                            .mask { LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .center) }
                            .frame(width: proxy.size.width * 0.66)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .transition(.opacity)
                }
            }
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .center, endPoint: .bottom)
            }
    }
}
