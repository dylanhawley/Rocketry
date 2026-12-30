//
//  LaunchPathView.swift
//  Rocketry
//

import Accessibility
import CoreLocation
import SwiftUI

/// Shows where a launch will fly over the camera's picture, and leads the user to the launch pad.
struct LaunchPathView: View {
    let launch: Launch
    @State private var tracker = SkyTracker()
    @State private var scene: LaunchPathScene?
    @State private var guidance = SkyGuidance.finding
    @State private var preview = FlightPreview()
    /// Whether the rocket is in the air right now, going by the planned time.
    @State private var isFlying = false
    @State private var isLiningUp = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var details: LaunchDetailed? { LaunchDetails.shared[launch] }

    var body: some View {
        ZStack {
            SkyLayer(
                tracker: tracker, scene: scene, net: launch.net, preview: preview,
                isFlying: isFlying, isLiningUp: isLiningUp, guidance: $guidance)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                topBar.padding(.horizontal, 18)
                if let scene { TapeLayer(tracker: tracker, target: scene.markerBearing) }
                if tracker.manualTurn == 0, tracker.problem == nil {
                    if tracker.needsCalibration {
                        hint("Move your phone in a figure eight to steady the compass.", systemImage: "infinity")
                    } else if tracker.usesCompassAlone, guidance != .inView, guidance != .following {
                        // With the path in view this is on the flight card, to not cover the path's labels.
                        hint(
                            "It's too dark or plain here for the camera to help. The compass alone can be a few degrees off.",
                            systemImage: "location.north.line")
                    }
                }
                Spacer(minLength: 0)
                bottom.padding(.horizontal, 18)
            }
            .padding(.top, 4)
            .padding(.bottom, 8)
        }
        .background(.black)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .sensoryFeedback(.impact(weight: .light), trigger: guidance == .inView) { _, isInView in isInView }
        .onChange(of: guidance) {
            guard guidance == .inView, let scene else { return }
            AccessibilityNotification.Announcement("\(scene.padName) is in view").post()
        }
        .onChange(of: sceneSource, initial: true) { updateScene() }
        .onAppear {
            tracker.start(pad: launch.location.coordinate)
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            tracker.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .task { await LaunchDetails.shared.follow(launch) }
        .task(id: flightTimes) { await followFlight() }
        .task(id: preview.startedAt) { await stopPreviewAtEnd() }
    }

    // MARK: Scene

    /// What the scene is made from. It is only worked out again when one of these changes.
    private struct SceneSource: Equatable {
        let latitude: Double?
        let longitude: Double?
        let net: Date
        let landings: [String]
    }

    private var sceneSource: SceneSource {
        let landings: [String] = (details?.boosterLandings ?? []).map { landing in
            let kind = landing.type?.abbrev ?? ""
            let place = landing.landing_location?.abbrev ?? ""
            let distance = landing.downrange_distance ?? 0
            return "\(kind) \(place) \(distance) \(landing.attempt == false)"
        }
        return SceneSource(
            latitude: tracker.location?.latitude, longitude: tracker.location?.longitude, net: launch.net, landings: landings)
    }

    private func updateScene() {
        scene = tracker.location.map { LaunchPathScene(launch: launch, details: details, viewer: $0) }
    }

    // MARK: Flight

    private struct FlightTimes: Equatable {
        /// `nil` if the launch is not about to fly.
        let liftoff: Date?
        let end: TimeInterval
    }

    private var flightTimes: FlightTimes {
        let canFly = launch.schedule.hasTime && launch.status != .hold && launch.status != .failure
        return FlightTimes(liftoff: canFly ? launch.net : nil, end: scene?.end ?? 0)
    }

    /// Switches from the preview to the real flight at liftoff, and back when it is over.
    private func followFlight() async {
        let times = flightTimes
        guard let liftoff = times.liftoff, times.end > 0, liftoff.timeIntervalSinceNow > -times.end else {
            isFlying = false
            return
        }
        let wait = liftoff.timeIntervalSinceNow
        if wait > 0 {
            isFlying = false
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
        }
        preview = FlightPreview()
        isFlying = true
        try? await Task.sleep(for: .seconds(max(liftoff.timeIntervalSinceNow + times.end, 0)))
        guard !Task.isCancelled else { return }
        isFlying = false
    }

    private func stopPreviewAtEnd() async {
        guard preview.startedAt != nil, let end = scene?.end else { return }
        try? await Task.sleep(for: .seconds(max(end - preview.position, 0) / FlightPreview.speed))
        guard !Task.isCancelled else { return }
        preview = FlightPreview(position: end)
    }

    // MARK: Top

    private var topBar: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 1) {
                Text(isLiningUp ? "Line up the view" : launch.mission.removingParenthesizedText())
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Group {
                    if isLiningUp {
                        Text("Drag left or right")
                    } else if launch.schedule.hasTime {
                        TimelineView(.periodic(from: MissionClock.timelineStart(for: launch.net), by: 1)) { timeline in
                            Text(clockText(at: timeline.date)).monospacedDigit()
                        }
                    } else {
                        Text(launch.schedule.dateText(in: .current))
                    }
                }
                .font(.footnote)
                .opacity(0.8)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .font(.headline)
                .frame(width: 46, height: 46)
                .contentShape(.circle)
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
        }
    }

    private func clockText(at date: Date) -> String {
        let sign = MissionClock.isCountingDown(at: date, to: launch.net) ? "T−" : "T+"
        return sign + MissionClock.text(from: date, to: launch.net)
    }

    private func hint(_ text: LocalizedStringKey, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.footnote)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, 18)
    }

    // MARK: Bottom

    @ViewBuilder
    private var bottom: some View {
        if let problem = tracker.problem {
            problemCard(problem)
        } else if isLiningUp {
            lineUpCard
        } else if let scene {
            switch guidance {
            case .finding:
                findingCard
            case .turn(let isRight, let isBehind):
                HStack(spacing: 12) {
                    CardText(
                        title: isRight ? "Turn right" : "Turn left",
                        text: "\(scene.padName) is \(side(isRight: isRight, isBehind: isBehind)), \(scene.placeText)")
                    Spacer(minLength: 0)
                    RadarLayer(tracker: tracker, target: scene.markerBearing)
                }
                .glassCard()
            case .raise:
                CardText(title: "Raise your phone", text: "\(scene.padName) is on the horizon in front of you.").glassCard()
            case .lower:
                CardText(title: "Lower your phone", text: "\(scene.padName) is on the horizon in front of you.").glassCard()
            case .inView, .following:
                VStack(alignment: .trailing, spacing: 12) {
                    lineUpButton
                    FlightCard(
                        scene: scene, net: launch.net, isFlying: isFlying,
                        hasPreciseLocation: tracker.hasPreciseLocation,
                        usesCompassAlone: tracker.usesCompassAlone && tracker.manualTurn == 0, preview: $preview)
                }
            }
        } else {
            findingCard
        }
    }

    private func side(isRight: Bool, isBehind: Bool) -> String {
        if isBehind { return "behind you" }
        return isRight ? "to your right" : "to your left"
    }

    private var findingCard: some View {
        HStack(spacing: 14) {
            ProgressView().tint(.white)
            CardText(
                title: tracker.location == nil ? "Finding where you are" : "Finding north",
                text: "Hold your phone up and point it at the horizon.")
        }
        .glassCard()
    }

    private var lineUpButton: some View {
        Button { withAnimation { isLiningUp = true } } label: {
            Label("Line up", systemImage: "arrow.left.and.right")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityHint("Corrects the compass by hand")
    }

    private var lineUpCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Drag until the marker sits on the launch pad, or on something you know the direction of.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button { tracker.manualTurn = 0 } label: {
                    Text("Reset")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(.white.opacity(0.18), in: .capsule)
                        .contentShape(.capsule)
                }
                .disabled(tracker.manualTurn == 0)
                Button { withAnimation { isLiningUp = false } } label: {
                    Text("Done")
                        .fontWeight(.semibold)
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(.white, in: .capsule)
                        .contentShape(.capsule)
                }
            }
            .buttonStyle(.plain)
        }
        .glassCard()
    }

    private func problemCard(_ problem: SkyTracker.Problem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            switch problem {
            case .cameraDenied:
                CardText(title: "Rocketry can't use the camera", text: "Allow it in Settings to see the path over the sky.")
            case .locationDenied:
                CardText(title: "Rocketry doesn't know where you are", text: "Allow your location in Settings to see where to look.")
            case .notSupported:
                CardText(title: "This doesn't work here", text: "Your device can't tell exactly where it is pointing.")
            }
            if problem != .notSupported {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Text("Open Settings")
                        .fontWeight(.semibold)
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(.white, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
        .glassCard()
    }
}

/// What the user has to do to see the launch pad or the path.
private enum SkyGuidance: Equatable {
    /// North or the user's place are not known yet.
    case finding
    case turn(isRight: Bool, isBehind: Bool)
    case raise, lower
    case inView
    /// The rocket is in the sky, wherever the phone points.
    case following

    init(camera: SkyCamera?, scene: LaunchPathScene?, previous: SkyGuidance, isFollowingRocket: Bool) {
        guard let camera, let scene, camera.size.width > 0 else {
            self = .finding
            return
        }
        if isFollowingRocket {
            self = .following
            return
        }
        // Coming into view takes a little more than staying there, so that the cards don't flicker.
        if scene.isOnScreen(camera, inset: previous == .inView ? 0 : 30) {
            self = .inView
            return
        }
        // A phone that points at the ground or straight up has no clear direction.
        let pitch = camera.pitch
        if pitch < -50 {
            self = .raise
            return
        }
        if pitch > 75 {
            self = .lower
            return
        }
        let turn = camera.turn(to: scene.markerBearing)
        let halfWidth = atan(Double(camera.size.width) / 2 / camera.focalLength) * 180 / .pi
        if abs(turn) < halfWidth - 6 {
            self = pitch < 0 ? .raise : .lower
            return
        }
        var isRight = turn > 0
        // With the pad right behind them, the user shouldn't be sent back and forth.
        if case .turn(let wasRight, _) = previous, abs(turn) > 160 { isRight = wasRight }
        self = .turn(isRight: isRight, isBehind: abs(turn) > 110)
    }
}

/// The time in the preview of a flight, which stands still or plays.
private struct FlightPreview: Equatable {
    /// How many times faster than real it plays.
    static let speed = 10.0

    /// Seconds after liftoff, when the preview stood still last.
    var position: TimeInterval = 0
    var startedAt: Date?

    var isPlaying: Bool { startedAt != nil }

    func time(at date: Date) -> TimeInterval {
        guard let startedAt else { return position }
        return position + max(date.timeIntervalSince(startedAt), 0) * Self.speed
    }
}

// MARK: - Layers

/// The camera's picture with the path. It is a view of its own because it changes on every frame.
private struct SkyLayer: View {
    let tracker: SkyTracker
    let scene: LaunchPathScene?
    let net: Date
    let preview: FlightPreview
    let isFlying: Bool
    let isLiningUp: Bool
    @Binding var guidance: SkyGuidance
    /// How far the finger was at the last change.
    @State private var dragged = CGSize.zero

    var body: some View {
        let camera = tracker.camera
        let newGuidance = SkyGuidance(
            camera: camera, scene: scene, previous: guidance, isFollowingRocket: isFollowingRocket)

        ZStack {
            if SkyTracker.hasCamera {
                CameraBackground(session: tracker.session)
            } else {
                PretendSky(camera: camera)
            }
            if let camera, let scene {
                TimelineView(.animation(paused: !isFlying && !preview.isPlaying)) { timeline in
                    LaunchPathOverlay(camera: camera, scene: scene, flightTime: flightTime(at: timeline.date))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(summary(camera: camera, scene: scene))
                if case .turn(let isRight, _) = newGuidance {
                    TurnArrow(degrees: degrees(camera.turn(to: scene.markerBearing), isRight: isRight), isRight: isRight)
                        .transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(.rect)
        .gesture(drag, isEnabled: isLiningUp || !SkyTracker.hasCamera)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { tracker.viewSize = $0 }
        .onChange(of: newGuidance, initial: true) {
            withAnimation(.smooth(duration: 0.3)) { guidance = newGuidance }
        }
    }

    /// While the rocket is in the sky, an arrow leads to it instead of to the launch pad.
    private var isFollowingRocket: Bool {
        guard let scene, let time = flightTime(at: .now) else { return false }
        return scene.rocket(at: time) != nil
    }

    /// `nil` before the preview was used, so that nothing hides the pad.
    private func flightTime(at date: Date) -> TimeInterval? {
        if isFlying { return date.timeIntervalSince(net) }
        let time = preview.time(at: date)
        return time > 0 ? time : nil
    }

    /// Past half a turn, the way in the given direction is longer than the shortest one.
    private func degrees(_ turn: Double, isRight: Bool) -> Double {
        (turn > 0) == isRight ? abs(turn) : 360 - abs(turn)
    }

    /// Follows the finger, wherever the phone points meanwhile.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let right = Double(value.translation.width - dragged.width)
                let down = Double(value.translation.height - dragged.height)
                dragged = value.translation
                guard let camera = tracker.camera else { return }
                let degreesPerPoint = 180 / Double.pi / camera.focalLength
                // Higher up in the sky, a turn moves things less.
                let level = max(cos(camera.pitch * .pi / 180), 0.3)
                if isLiningUp {
                    tracker.manualTurn += right * degreesPerPoint / level
                } else {
                    tracker.look(right: -right * degreesPerPoint / level, up: down * degreesPerPoint)
                }
            }
            .onEnded { _ in dragged = .zero }
    }

    /// Such as "Launch pad 40, 14 miles east, 127 degrees to your left".
    private func summary(camera: SkyCamera, scene: LaunchPathScene) -> String {
        let turn = Int(camera.turn(to: scene.padBearing).rounded())
        let side: String
        if abs(turn) < 5 {
            side = "straight ahead"
        } else {
            side = "\(abs(turn)) degrees to your \(turn > 0 ? "right" : "left")"
        }
        return "\(scene.padName), \(scene.placeText), \(side)"
    }
}

private struct TapeLayer: View {
    let tracker: SkyTracker
    let target: Double

    var body: some View {
        if let camera = tracker.camera {
            CompassTape(bearing: camera.bearing, target: target)
        }
    }
}

private struct RadarLayer: View {
    let tracker: SkyTracker
    let target: Double

    var body: some View {
        if let camera = tracker.camera {
            TurnRadar(turn: camera.turn(to: target))
        }
    }
}

/// Dusk over dark ground, for the Simulator, which has no camera.
private struct PretendSky: View {
    let camera: SkyCamera?

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.13, blue: 0.31), Color(red: 0.29, green: 0.34, blue: 0.57),
                    Color(red: 0.84, green: 0.59, blue: 0.62)
                ],
                startPoint: .top, endPoint: .bottom)
            if let camera, let horizon = camera.project(bearing: camera.bearing, elevation: 0) {
                // Moved rather than padded, which would make the whole screen's layout taller.
                Color(red: 0.05, green: 0.05, blue: 0.1)
                    .offset(y: min(max(horizon.y, 0), camera.size.height))
            }
        }
    }
}

// MARK: - Flight card

/// Explains the path and plays the flight, or follows the real one.
private struct FlightCard: View {
    let scene: LaunchPathScene
    let net: Date
    let isFlying: Bool
    let hasPreciseLocation: Bool
    let usesCompassAlone: Bool
    @Binding var preview: FlightPreview

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !scene.isAboveHorizon {
                CardText(title: "You can't see it from here", text: "The pad is \(scene.placeText). The rocket stays below the horizon.")
            } else {
                if let rise = scene.rise {
                    CardText(title: "Watch this spot at \(MissionClock.text(forOffset: rise.time))", text: riseText(rise))
                }
                if !scene.flights.isEmpty {
                    TimelineView(.animation(paused: !isFlying && !preview.isPlaying)) { timeline in
                        player(time: time(at: timeline.date))
                    }
                }
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .glassCard()
    }

    private func riseText(_ rise: SkyPoint) -> String {
        let turn = scene.highest.map { SkyCamera.turn(from: rise.bearing, to: $0.bearing) } ?? 0
        let way = if turn > 3 { "up and to the right" } else if turn < -3 { "up and to the left" } else { "straight up" }
        return "The rocket is hidden for the first \(Int(rise.time)) seconds, then climbs \(way)."
    }

    private var note: String {
        var notes: [String] = []
        if scene.isFar { notes.append("At \(scene.distanceText), it is likely too far away to notice.") }
        if let flight = scene.flights.first {
            if scene.flights.count > 1 { notes.append("This launch could fly either way.") }
            notes.append(flight.path.profile.isBorrowed
                ? "Estimated path. This rocket's own flight data isn't known."
                : "Estimated path. It can shift by a few degrees.")
        } else {
            notes.append("This launch's direction isn't known, so only the pad is shown.")
        }
        if usesCompassAlone {
            notes.append("It's too dark or plain here for the camera to help, so this goes by the compass alone.")
        }
        // Being off by a few miles makes little difference from far away.
        if !hasPreciseLocation, scene.padDistance < 100_000 {
            notes.append("Without your exact location, the marker can be further off.")
        }
        return notes.joined(separator: " ")
    }

    private func time(at date: Date) -> TimeInterval {
        let time = isFlying ? date.timeIntervalSince(net) : preview.time(at: date)
        return min(max(time, 0), scene.end)
    }

    private func player(time: TimeInterval) -> some View {
        HStack(spacing: 12) {
            if !isFlying {
                Button(preview.isPlaying ? "Pause" : "Play", systemImage: preview.isPlaying ? "pause.fill" : "play.fill") {
                    togglePlaying()
                }
                .labelStyle(.iconOnly)
                .font(.title3)
                .foregroundStyle(.black)
                .frame(width: 46, height: 46)
                .background(.white, in: .circle)
                .contentShape(.circle)
                .buttonStyle(.plain)
            }
            VStack(spacing: 2) {
                HStack {
                    Text(isFlying ? "In flight" : "Preview the flight").fontWeight(.semibold)
                    Spacer(minLength: 8)
                    Text(MissionClock.text(forOffset: time))
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.75))
                }
                FlightScrubber(time: time, end: scene.end, ticks: ticks) { preview = FlightPreview(position: $0) }
                    .allowsHitTesting(!isFlying)
            }
        }
    }

    /// Stage separation and the landings of boosters.
    private var ticks: [TimeInterval] {
        guard let flight = scene.flights.first else { return [] }
        return [flight.path.separation] + flight.descents.map(\.landing)
    }

    private func togglePlaying() {
        let now = Date.now
        if preview.isPlaying {
            preview = FlightPreview(position: time(at: now))
        } else {
            // At the end it starts over.
            let start = preview.position < scene.end - 1 ? preview.position : 0
            preview = FlightPreview(position: start, startedAt: now)
        }
    }
}

/// A bar with the time of the flight, to drag through it.
private struct FlightScrubber: View {
    let time: TimeInterval
    let end: TimeInterval
    let ticks: [TimeInterval]
    let scrub: (TimeInterval) -> Void

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let place = width * share(of: time)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25)).frame(height: 5)
                Capsule()
                    .fill(LinearGradient(
                        colors: [Color(red: 1, green: 0.54, blue: 0.24), Color(red: 1, green: 0.88, blue: 0.68)],
                        startPoint: .leading, endPoint: .trailing))
                    .frame(width: place, height: 5)
                ForEach(ticks.indices, id: \.self) { index in
                    Rectangle()
                        .fill(.white.opacity(0.7))
                        .frame(width: 2, height: 9)
                        .offset(x: width * share(of: ticks[index]) - 1)
                }
                Circle()
                    .fill(.white)
                    .frame(width: 19, height: 19)
                    .shadow(color: .launchPad, radius: 7)
                    .offset(x: place - 9.5)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    guard width > 0 else { return }
                    scrub(min(max(Double(value.location.x / width), 0), 1) * end)
                }
            )
        }
        .frame(height: 30)
        .accessibilityElement()
        .accessibilityLabel("Time in the flight")
        .accessibilityValue(MissionClock.text(forOffset: time))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: scrub(min(time + 15, end))
            case .decrement: scrub(max(time - 15, 0))
            @unknown default: break
            }
        }
    }

    private func share(of time: TimeInterval) -> CGFloat {
        end > 0 ? CGFloat(min(max(time / end, 0), 1)) : 0
    }
}

/// What is the matter, with a line that explains it.
private struct CardText: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title2.weight(.semibold))
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// The glass at the bottom of the screen that holds what the user can do.
    func glassCard() -> some View {
        padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 30))
    }
}

// MARK: - Launch page

/// Opens the launch path from the launch's page.
struct LaunchPathCard: View {
    let launch: Launch
    @State private var isPresented = false

    var body: some View {
        Button { isPresented = true } label: {
            HStack(spacing: 13) {
                PathIcon()
                    .stroke(Color.launchPad, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                    .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("See the path in the sky").fontWeight(.semibold)
                    Text("Point your phone where it will fly")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.65))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.leading)
            .padding()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .infoCard()
        .fullScreenCover(isPresented: $isPresented) { LaunchPathView(launch: launch) }
    }
}

/// The corners of a viewfinder around a curved path.
private struct PathIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for turn in 0..<4 {
            var corner = Path()
            corner.move(to: CGPoint(x: -14, y: -7))
            corner.addLine(to: CGPoint(x: -14, y: -12))
            corner.addQuadCurve(to: CGPoint(x: -12, y: -14), control: CGPoint(x: -14, y: -14))
            corner.addLine(to: CGPoint(x: -7, y: -14))
            path.addPath(corner, transform: CGAffineTransform(rotationAngle: CGFloat(turn) * .pi / 2))
        }
        path.move(to: CGPoint(x: -8, y: 8))
        path.addCurve(to: CGPoint(x: 8, y: -8), control1: CGPoint(x: -6, y: -1), control2: CGPoint(x: -1, y: -6))
        let scale = min(rect.width, rect.height) / 34
        return path
            .applying(CGAffineTransform(scaleX: scale, y: scale))
            .offsetBy(dx: rect.midX, dy: rect.midY)
    }
}
