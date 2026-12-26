//
//  WatchButton.swift
//  Rocketry
//
//  Created by Dylan Hawley on 12/9/24.
//

import SwiftUI

/// A webcast that is playing inside the app.
struct PlayingWebcast: Identifiable {
    let launch: Launch
    let webcast: LaunchDetailed.VidURL

    var id: String { launch.code }
}

extension View {
    /// Shows the playing webcast. This belongs on a view that stays, unlike the watch button,
    /// which goes away when a stream ends and would take the player with it.
    func missionView(for playing: Binding<PlayingWebcast?>) -> some View {
        fullScreenCover(item: playing) { MissionView(launch: $0.launch, webcast: $0.webcast) }
    }
}

/// Opens a launch's webcast: inside the app if it can play there, and otherwise where it is hosted.
struct WatchButton: View {
    let launch: Launch
    let webcast: LaunchDetailed.VidURL
    @Binding var playing: PlayingWebcast?
    /// Leaves out the longer text, to fit a list row.
    var isCompact = false

    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if webcast.youTubeID != nil {
                playing = PlayingWebcast(launch: launch, webcast: webcast)
            } else if let destination = webcast.destination {
                openURL(destination)
            }
        } label: {
            // A label would get the wide icon column of a list when it is in a row.
            HStack(spacing: isCompact ? 6 : 8) {
                Image(systemName: "play.fill")
                Text(isCompact ? "Watch" : title)
            }
            .font(isCompact ? .subheadline.weight(.semibold) : .headline)
            .foregroundStyle(.white)
            .padding(.horizontal, isCompact ? 14 : 24)
            .padding(.vertical, isCompact ? 8 : 13)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel(title)
        .accessibilityHint("\(webcast.source)\(webcast.youTubeID == nil ? ", opens outside Rocketry" : "")")
    }

    private var title: String {
        if webcast.isLive { return "Watch Live" }
        return launch.net < .now ? "Watch the Replay" : "Watch the Webcast"
    }
}

/// The watch button with who streams the webcast and when.
struct WebcastSection: View {
    let launch: Launch
    let webcast: LaunchDetailed.VidURL
    @Binding var playing: PlayingWebcast?
    @AppStorage("usePadTimeZone") private var usePadTimeZone: Bool = false

    var body: some View {
        VStack(spacing: 10) {
            WatchButton(launch: launch, webcast: webcast, playing: $playing)
            HStack(spacing: 6) {
                if webcast.isLive { LiveBadge() }
                Text(caption)
            }
            .font(.subheadline.weight(.medium))
            .shadow(color: .black.opacity(0.6), radius: 3)
        }
        .frame(maxWidth: .infinity)
    }

    private var caption: String {
        // A start on another day would need a date too, and the launch's own date says enough.
        guard !webcast.isLive, let start = webcast.start_time, start > .now,
              launch.net.timeIntervalSince(start) < 12 * 60 * 60 else { return webcast.source }
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = usePadTimeZone ? launch.timeZone : .current
        return "\(webcast.source) · from \(start.formatted(style))"
    }
}

struct LiveBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Circle().frame(width: 6, height: 6)
            Text("LIVE")
        }
        .font(.caption2.bold())
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.red, in: .rect(cornerRadius: 6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live")
    }
}
