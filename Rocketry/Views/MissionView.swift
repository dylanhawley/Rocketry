//
//  MissionView.swift
//  Rocketry
//

import SwiftUI

/// Plays a launch's webcast above the countdown and the steps of the flight.
struct MissionView: View {
    let launch: Launch
    @State private var webcast: LaunchDetailed.VidURL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    init(launch: Launch, webcast: LaunchDetailed.VidURL) {
        self.launch = launch
        _webcast = State(initialValue: webcast)
    }

    private var details: LaunchDetailed? { LaunchDetails.shared[launch] }

    /// The webcast as it was last downloaded, since it can go live while it is on screen.
    private var current: LaunchDetailed.VidURL {
        details?.vid_urls.first { $0.url == webcast.url } ?? webcast
    }

    var body: some View {
        VStack(spacing: 0) {
            if let id = webcast.youTubeID {
                WebcastPlayer(youTubeID: id)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(maxWidth: 900)
                    .frame(maxWidth: .infinity)
                    .background(.black)
            }
            ScrollView {
                VStack(spacing: 16) {
                    header
                    if launch.schedule.hasTime {
                        TimelineView(.periodic(from: MissionClock.timelineStart(for: launch.net), by: 1)) { timeline in
                            VStack(spacing: 16) {
                                if !isOver(at: timeline.date) { clock(at: timeline.date) }
                                if let steps = details?.flightSteps, !steps.isEmpty {
                                    FlightStepsView(
                                        steps: steps,
                                        elapsed: timeline.date.timeIntervalSince(launch.net),
                                        showsProgress: !isOver(at: timeline.date))
                                }
                            }
                        }
                    }
                    launch.weather.map { ConditionsView(weather: $0) }
                }
                .padding()
            }
            .scrollIndicators(.hidden)
            .background {
                WeatherAnimationView(launch: launch)
                    .overlay(.black.opacity(0.4))
                    .ignoresSafeArea(edges: [.bottom, .horizontal])
            }
        }
        .background(.black)
        .preferredColorScheme(.dark)
        .task { await LaunchDetails.shared.follow(launch) }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(launch.mission.removingParenthesizedText())
                    .font(.title2.bold())
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                HStack(spacing: 8) {
                    if current.isLive { LiveBadge() }
                    source
                }
            }
            Spacer(minLength: 0)
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(.circle)
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
        }
    }

    /// Who streams the webcast, with a menu if others do too.
    @ViewBuilder
    private var source: some View {
        let others = (details?.webcasts ?? []).filter { $0.url != webcast.url }
        if others.isEmpty {
            Text(webcast.source).foregroundStyle(.white.opacity(0.75))
        } else {
            Menu {
                ForEach(others, id: \.url) { other in
                    Button {
                        if other.youTubeID != nil {
                            webcast = other
                        } else if let destination = other.destination {
                            openURL(destination)
                        }
                    } label: {
                        Label(other.source, systemImage: other.youTubeID != nil ? "play.rectangle" : "arrow.up.right")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(webcast.source)
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
                .foregroundStyle(.white.opacity(0.75))
            }
            .accessibilityHint("Shows other streams")
        }
    }

    /// Whether the flight is in the past, so that the video is a replay.
    private func isOver(at date: Date) -> Bool {
        date.timeIntervalSince(launch.net) > 3 * 60 * 60 || (hasEnded && !current.isLive)
    }

    private var hasEnded: Bool {
        switch launch.status {
        case .deployed, .success, .partialFailure, .failure: true
        default: false
        }
    }

    private var hasLiftedOff: Bool { launch.status == .inFlight || hasEnded }

    private func clock(at date: Date) -> some View {
        let isCountingDown = MissionClock.isCountingDown(at: date, to: launch.net)
        return VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(isCountingDown ? "T−" : "T+").font(.system(size: 38, weight: .light)).opacity(0.8)
                Text(MissionClock.text(from: date, to: launch.net))
                    .font(.system(size: 80, weight: .light))
                    .monospacedDigit()
            }
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            Text(clockCaption(isCountingDown: isCountingDown)).fontWeight(.medium)
        }
        .frame(maxWidth: .infinity)
        .shadow(color: .black.opacity(0.4), radius: 2)
        .accessibilityElement(children: .combine)
    }

    /// The launch service can be minutes behind a delay, so a passed time alone does not mean liftoff.
    private func clockCaption(isCountingDown: Bool) -> String {
        if launch.status == .hold { return "On hold" }
        let time = launch.schedule.timeText(in: usePadTimeZone ? launch.timeZone : .current)
        if isCountingDown { return "Liftoff at \(time)" }
        return hasLiftedOff ? "Lifted off at \(time)" : "Liftoff was planned for \(time)"
    }

    @AppStorage("usePadTimeZone") private var usePadTimeZone: Bool = false
}

/// The steps of a countdown and flight, joined by a line that fills up as they pass.
struct FlightStepsView: View {
    let steps: [FlightStep]
    /// Seconds since liftoff, negative before it.
    let elapsed: TimeInterval
    /// Marks the steps that have passed and the next one. A replay does without.
    var showsProgress = true

    var body: some View {
        let next = showsProgress ? steps.firstIndex { $0.offset > elapsed } : nil
        // Steps long past would push the next one off the screen.
        let first = showsProgress ? max((next ?? steps.count) - 2, 0) : 0

        VStack(alignment: .leading, spacing: 0) {
            Label("FLIGHT PLAN", systemImage: "list.bullet")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
                .labelStyle(CustomLabel(spacing: 4))
                .padding(.bottom, 8)
            ForEach(first..<steps.count, id: \.self) { index in
                row(steps[index], isPast: showsProgress && steps[index].offset <= elapsed,
                    isNext: index == next, isLast: index == steps.count - 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .infoCard()
        .animation(.default, value: next)
    }

    private func row(_ step: FlightStep, isPast: Bool, isNext: Bool, isLast: Bool) -> some View {
        HStack(spacing: 12) {
            marker(for: step, isPast: isPast, isNext: isNext)
                .frame(width: 24)
                .frame(maxHeight: .infinity)
                .background(alignment: .top) {
                    if !isLast {
                        // Runs from the middle of this row to the middle of the next.
                        GeometryReader { proxy in
                            Rectangle()
                                .fill(.white.opacity(isPast ? 0.9 : 0.25))
                                .frame(width: 2, height: proxy.size.height)
                                .position(x: proxy.size.width / 2, y: proxy.size.height)
                        }
                    }
                }
            VStack(alignment: .leading, spacing: 0) {
                Text(step.name).fontWeight(step.offset == 0 ? .bold : .medium)
                if isNext {
                    Text("Next, in \(MissionClock.text(from: .init(timeIntervalSinceReferenceDate: elapsed), to: .init(timeIntervalSinceReferenceDate: step.offset)))")
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.orange.mix(with: .white, by: 0.4))
                }
            }
            Spacer(minLength: 0)
            Text(step.offset == 0 ? "T−0" : MissionClock.text(forOffset: step.offset))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.7))
        }
        .opacity(isPast ? 0.7 : 1)
        .frame(height: isNext ? 50 : 36)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isPast ? "Done" : "")
    }

    @ViewBuilder
    private func marker(for step: FlightStep, isPast: Bool, isNext: Bool) -> some View {
        if step.offset == 0 {
            Image("rocket.fill")
                .font(.system(size: 13))
                .foregroundStyle(.black)
                .frame(width: 24, height: 24)
                .background(isNext ? .orange : .white, in: .circle)
        } else if isNext {
            Circle().fill(.orange).frame(width: 14, height: 14)
                .background { Circle().fill(.orange.opacity(0.3)).padding(-5) }
        } else {
            Circle().fill(isPast ? .white : Color(white: 0.6)).frame(width: 10, height: 10)
        }
    }
}
