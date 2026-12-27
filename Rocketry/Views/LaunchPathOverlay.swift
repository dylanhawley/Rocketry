//
//  LaunchPathOverlay.swift
//  Rocketry
//

import CoreLocation
import SwiftUI

/// What a launch looks like from one place: where the pad is, and the ways of the rocket and its boosters.
///
/// It is worked out once for a viewer, so that drawing it on every frame is cheap.
struct LaunchPathScene {
    /// One way the launch could go.
    struct Flight {
        let path: FlightPath
        /// The parts of the climb that are above the horizon.
        let climb: [SkyPoint]
        /// Every half minute of the first five.
        let marks: [SkyPoint]
        let descents: [Descent]
    }

    struct Descent {
        let booster: BoosterReturn
        /// The parts above the horizon.
        let points: [SkyPoint]
        let start: TimeInterval
        let landing: TimeInterval
    }

    let viewer: CLLocationCoordinate2D
    /// Such as "Launch pad 40".
    let padName: String
    /// Degrees clockwise from north.
    let padBearing: Double
    /// In meters.
    let padDistance: Double
    /// Most likely first. Empty if the direction of the launch is not known.
    let flights: [Flight]
    /// Where the rocket comes into view, if the pad is so far below the horizon that this takes a while.
    let rise: SkyPoint?
    /// The highest point of the most likely climb.
    let highest: SkyPoint?
    /// Whether the launch is likely too far away to notice, even in good weather.
    let isFar: Bool

    init(launch: Launch, details: LaunchDetailed?, viewer: CLLocationCoordinate2D) {
        self.viewer = viewer
        let place = launch.location.coordinate
        let pad = SkyPoint(time: 0, altitude: 0, above: place, from: viewer)
        padName = Self.padName(launch.location.name)
        padBearing = pad.bearing
        padDistance = pad.distance
        isFar = !Viewpoint(viewer).canSee(launch)

        flights = FlightPath.paths(for: launch, details: details).map { path in
            let climb = path.climb(from: viewer)
            let marks = stride(from: 30.0, through: 300.0, by: 30.0)
                .filter { $0 <= path.duration }
                .map { path.climbPoint(at: $0, from: viewer) }
                .filter { $0.elevation > 0 }
            let descents: [Descent] = path.boosters.compactMap { booster in
                let points = path.descent(of: booster, from: viewer)
                guard let first = points.first, let last = points.last else { return nil }
                let visible = points.filter { $0.elevation > 0 }
                return Descent(booster: booster, points: visible, start: first.time, landing: last.time)
            }
            return Flight(path: path, climb: climb.filter { $0.elevation > 0 }, marks: marks, descents: descents)
        }
        highest = flights.first?.climb.highest
        rise = flights.first?.climb.first.flatMap { $0.time > 10 ? $0 : nil }
    }

    /// Where the marker stands on the horizon.
    var markerBearing: Double { rise?.bearing ?? padBearing }

    /// Whether any of the flight shows above the horizon. Without a known path that can't be ruled out.
    var isAboveHorizon: Bool {
        flights.isEmpty || (highest?.elevation ?? 0) > 1
    }

    /// When the preview is over: in orbit, or once the boosters are down.
    var end: TimeInterval {
        guard let flight = flights.first else { return 0 }
        return max(flight.path.duration, flight.descents.map(\.landing).max() ?? 0)
    }

    /// The rocket on its most likely way, or `nil` when it can't be seen.
    func rocket(at time: TimeInterval) -> SkyPoint? {
        guard let path = flights.first?.path, time >= 0, time <= path.duration else { return nil }
        let rocket = path.climbPoint(at: time, from: viewer)
        return rocket.elevation > 0 ? rocket : nil
    }

    var distanceText: String { Self.text(forDistance: padDistance) }
    /// Such as "14 miles east".
    var placeText: String { "\(distanceText) \(Self.direction(of: padBearing))" }

    static func text(forDistance meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters).formatted(
            .measurement(width: .wide, usage: .road, numberFormatStyle: .number.precision(.significantDigits(1...2))))
    }

    /// The direction in words, such as "northeast".
    static func direction(of bearing: Double) -> String {
        let names = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
        return names[(Int((bearing / 45).rounded()) % 8 + 8) % 8]
    }

    /// A short name, such as "Launch pad 40" for "Space Launch Complex 40".
    static func padName(_ name: String) -> String {
        guard let match = name.firstMatch(of: /^(?:(?:Space )?Launch Complex |S?LC-)(\d+\w*)/) else { return name }
        return "Launch pad \(match.1)"
    }

    /// Whether the marker or the path can be seen on screen.
    /// - Parameter inset: How far from the left and right edges it has to be.
    func isOnScreen(_ camera: SkyCamera, inset: Double = 0) -> Bool {
        let area = CGRect(origin: .zero, size: camera.size).insetBy(dx: inset, dy: 0)
        if let marker = camera.project(bearing: markerBearing, elevation: 0), area.contains(marker) { return true }
        // Later parts are far away and faint, so they are not worth looking for.
        for flight in flights {
            for point in flight.climb where point.time <= 240 {
                if let place = camera.project(point), area.contains(place) { return true }
            }
        }
        return false
    }
}

/// Draws the launch path over the sky.
struct LaunchPathOverlay: View {
    let camera: SkyCamera
    let scene: LaunchPathScene
    /// Shows the rocket where it is at this time after liftoff.
    let flightTime: TimeInterval?

    var body: some View {
        Canvas { context, size in
            let lines = scene.flights.map { pieces(of: $0) }
            drawGlow(lines, in: context)
            drawCore(lines, in: context)
            drawDescents(in: context)
            drawMarker(in: context)
            drawMarks(in: context)
            drawBoosterLabel(in: context, size: size)
            drawMarkerLabel(in: context, size: size)
            drawRocket(in: context)
            drawPointer(in: context, size: size)
        }
        .allowsHitTesting(false)
    }

    // MARK: Climb

    /// A stretch of the climb in one color.
    private struct Piece {
        let color: Color
        var path = Path()
    }

    /// How strongly a flight is drawn. Another direction that is also possible is fainter.
    private func strength(of index: Int) -> Double { index == 0 ? 1 : 0.4 }

    private func pieces(of flight: LaunchPathScene.Flight) -> [Piece] {
        guard !flight.climb.isEmpty else { return [] }
        var pieces: [Piece] = []
        var tone = -1
        // The path starts at the marker, since the first point can be a little above the horizon.
        var previous = camera.project(bearing: scene.markerBearing, elevation: 0)
        for point in flight.climb {
            let place = camera.project(point)
            if let start = previous, let end = place, isNearScreen(start, end) {
                let newTone = Int(min(max((point.time - 20) / 200, 0), 1) * 20)
                if newTone != tone {
                    tone = newTone
                    var piece = Piece(color: Self.color(forTone: newTone))
                    piece.path.move(to: start)
                    pieces.append(piece)
                }
                pieces[pieces.count - 1].path.addLine(to: end)
            } else {
                tone = -1
            }
            previous = place
        }
        return pieces
    }

    /// From orange near the pad to pale blue high up, where the flame spreads out.
    private static func color(forTone tone: Int) -> Color {
        let k = Double(tone) / 20
        return Color(red: (255 - 120 * k) / 255, green: (150 + 60 * k) / 255, blue: (70 + 185 * k) / 255)
    }

    /// Leaves out what is far outside the screen, where it would only make the blurred layers larger.
    private func isNearScreen(_ start: CGPoint, _ end: CGPoint) -> Bool {
        let area = CGRect(origin: .zero, size: camera.size).insetBy(dx: -100, dy: -100)
        guard max(start.x, end.x) > area.minX, min(start.x, end.x) < area.maxX else { return false }
        return max(start.y, end.y) > area.minY && min(start.y, end.y) < area.maxY
    }

    private func stroke(_ lines: [[Piece]], width: Double, in context: GraphicsContext) {
        let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        for (index, pieces) in lines.enumerated().reversed() {
            var context = context
            context.opacity *= strength(of: index)
            for piece in pieces {
                context.stroke(piece.path, with: .color(piece.color), style: style)
            }
        }
    }

    /// Each layer is blurred once as a whole. Blurring every line is far too slow for 60 frames a second.
    private func drawGlow(_ lines: [[Piece]], in context: GraphicsContext) {
        var wide = context
        wide.opacity = 0.3
        wide.addFilter(.blur(radius: 10))
        wide.drawLayer { layer in
            stroke(lines, width: 30, in: layer)
        }
        var narrow = context
        narrow.opacity = 0.75
        narrow.addFilter(.blur(radius: 4))
        narrow.drawLayer { layer in
            stroke(lines, width: 9, in: layer)
            drawBeam(in: layer, width: 12, height: 120)
        }
    }

    private func drawCore(_ lines: [[Piece]], in context: GraphicsContext) {
        stroke(lines, width: 3.4, in: context)
        for (index, pieces) in lines.enumerated() {
            for piece in pieces {
                context.stroke(
                    piece.path, with: .color(.white.opacity(0.9 * strength(of: index))),
                    style: StrokeStyle(lineWidth: 1.2, lineCap: .butt, lineJoin: .round))
            }
        }
    }

    private func drawMarks(in context: GraphicsContext) {
        guard let flight = scene.flights.first else { return }
        var shaded = context
        shaded.addFilter(.shadow(color: .black.opacity(0.6), radius: 3))
        shaded.drawLayer { layer in
            var lastLabel: CGPoint?
            for mark in flight.marks {
                guard let place = camera.project(mark), isNearScreen(place, place) else { continue }
                let isMinute = Int(mark.time) % 60 == 0
                layer.fill(circle(at: place, radius: isMinute ? 4 : 2.4), with: .color(.white))
                guard isMinute else { continue }
                // Far down the path the minutes come close together.
                if let last = lastLabel, hypot(last.x - place.x, last.y - place.y) < 36 { continue }
                lastLabel = place
                let label: Text = Text("\(Int(mark.time) / 60) min").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                layer.draw(label, at: CGPoint(x: place.x + 10, y: place.y - 10), anchor: .leading)
            }
        }
    }

    // MARK: Boosters

    private static let mint = Color(red: 0.38, green: 0.94, blue: 0.77)

    private func drawDescents(in context: GraphicsContext) {
        for (index, flight) in scene.flights.enumerated() {
            var glowing = context
            glowing.opacity = strength(of: index)
            glowing.addFilter(.shadow(color: Self.mint.opacity(0.8), radius: 6))
            for descent in flight.descents {
                glowing.stroke(
                    dottedPath(of: descent), with: .color(Self.mint),
                    style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round, dash: [1, 9]))
            }
        }
    }

    /// Starts at the landing, so that the dots stay in place there while the other end moves off the screen.
    private func dottedPath(of descent: LaunchPathScene.Descent) -> Path {
        var path = Path()
        var previous: CGPoint?
        var isDrawing = false
        for point in descent.points.reversed() {
            let place = camera.project(point)
            if let start = previous, let end = place, isNearScreen(start, end) {
                if !isDrawing { path.move(to: start) }
                path.addLine(to: end)
                isDrawing = true
            } else {
                isDrawing = false
            }
            previous = place
        }
        return path
    }

    private func drawBoosterLabel(in context: GraphicsContext, size: CGSize) {
        guard let descents = scene.flights.first?.descents, let descent = descents.first else { return }
        // On the way down, near where it lands, as long as that is on screen.
        let wanted = descent.start + (descent.landing - descent.start) * 0.85
        // The label is above that point, and has to stay below the compass.
        let area = CGRect(origin: .zero, size: size).insetBy(dx: 24, dy: 0)
            .intersection(CGRect(x: 0, y: 280, width: size.width, height: max(size.height - 480, 0)))
        var nearest: (place: CGPoint, gap: Double)?
        for point in descent.points {
            let gap = abs(point.time - wanted)
            guard gap < nearest?.gap ?? .infinity, let place = camera.project(point), area.contains(place) else { continue }
            nearest = (place, gap)
        }
        guard let anchor = nearest?.place else { return }

        let title = context.resolve(
            Text(descents.count > 1 ? "Boosters return" : "Booster returns")
                .font(.footnote.weight(.semibold)).foregroundStyle(Self.mint))
        let detail = context.resolve(
            Text("Lands \(MissionClock.text(forOffset: descent.landing))")
                .font(.footnote).foregroundStyle(.white.opacity(0.8)))
        let (titleSize, detailSize) = (title.measure(in: size), detail.measure(in: size))
        let width = max(titleSize.width, detailSize.width) + 22
        let height = titleSize.height + detailSize.height + 12

        // On the side with more room.
        let isLeft = anchor.x > size.width / 2
        let box = CGRect(
            x: isLeft ? anchor.x - 34 - width : anchor.x + 34, y: anchor.y - 62 - height / 2, width: width, height: height)
        var leader = Path()
        leader.move(to: anchor)
        leader.addLine(to: CGPoint(x: isLeft ? box.maxX : box.minX, y: box.midY))
        context.stroke(leader, with: .color(.white.opacity(0.55)), lineWidth: 1)
        let shape = Path(roundedRect: box, cornerRadius: 12)
        context.fill(shape, with: .color(Color(red: 0.05, green: 0.055, blue: 0.12).opacity(0.7)))
        context.stroke(shape, with: .color(.white.opacity(0.2)), lineWidth: 1)
        context.draw(title, at: CGPoint(x: box.minX + 11, y: box.minY + 6), anchor: .topLeading)
        context.draw(detail, at: CGPoint(x: box.minX + 11, y: box.minY + 6 + titleSize.height), anchor: .topLeading)
    }

    // MARK: Pad

    private static let gold = Color(red: 1, green: 0.79, blue: 0.5)

    /// The marker's place, and how far the horizon is tilted there because the phone is.
    private var marker: (place: CGPoint, tilt: Angle)? {
        guard let place = camera.project(bearing: scene.markerBearing, elevation: 0),
              let above = camera.project(bearing: scene.markerBearing, elevation: 1),
              isNearScreen(place, place) else { return nil }
        return (place, Angle(radians: Double(atan2(above.x - place.x, place.y - above.y))))
    }

    /// A beam of light that stands on the horizon at the marker and fades upwards.
    private func drawBeam(in context: GraphicsContext, width: Double, height: Double) {
        guard let marker else { return }
        var context = context
        context.translateBy(x: marker.place.x, y: marker.place.y)
        context.rotate(by: marker.tilt)
        context.fill(
            Path(CGRect(x: -width / 2, y: -height, width: width, height: height)),
            with: .linearGradient(
                Gradient(colors: [Self.gold, Self.gold.opacity(0)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: -height)))
    }

    private func drawMarker(in context: GraphicsContext) {
        guard let marker else { return }
        drawBeam(in: context, width: 2.4, height: 150)
        var rings = context
        rings.translateBy(x: marker.place.x, y: marker.place.y)
        rings.rotate(by: marker.tilt)
        let sizes: [(radius: Double, opacity: Double)] = [(9, 0.95), (19, 0.5), (31, 0.22)]
        for ring in sizes {
            let height = ring.radius * 0.36
            let area = CGRect(x: -ring.radius, y: -height, width: ring.radius * 2, height: height * 2)
            rings.stroke(Path(ellipseIn: area), with: .color(Self.gold.opacity(ring.opacity)), lineWidth: 2)
        }
    }

    private func drawMarkerLabel(in context: GraphicsContext, size: CGSize) {
        guard let place = marker?.place, place.x > -20, place.x < size.width + 20 else { return }
        var name = scene.padName
        var detail = scene.distanceText
        if let rise = scene.rise {
            name = "Comes into view here"
            detail = "\(MissionClock.text(forOffset: rise.time)) · pad is \(scene.distanceText) away"
        }
        var shaded = context
        shaded.addFilter(.shadow(color: .black.opacity(0.7), radius: 4))
        shaded.drawLayer { layer in
            let title = layer.resolve(Text(name).font(.callout.weight(.semibold)).foregroundStyle(.white))
            let subtitle = layer.resolve(Text(detail).font(.footnote).foregroundStyle(.white.opacity(0.85)))
            let (titleSize, subtitleSize) = (title.measure(in: size), subtitle.measure(in: size))
            // Stays readable when the marker is at the edge.
            let half = max(titleSize.width, subtitleSize.width) / 2 + 14
            let x = half * 2 < size.width ? min(max(place.x, half), size.width - half) : size.width / 2
            layer.draw(title, at: CGPoint(x: x, y: place.y + 22), anchor: .top)
            layer.draw(subtitle, at: CGPoint(x: x, y: place.y + 22 + titleSize.height), anchor: .top)
        }
    }

    // MARK: Rocket

    private func drawRocket(in context: GraphicsContext) {
        guard let flightTime, flightTime >= 0 else { return }
        for (index, flight) in scene.flights.enumerated() {
            if flightTime <= flight.path.duration {
                let rocket = flight.path.climbPoint(at: flightTime, from: scene.viewer)
                // At liftoff the pad can be a hair below the horizon.
                let isAtStart = flightTime < 10 && scene.rise == nil
                let place = isAtStart
                    ? camera.project(bearing: rocket.bearing, elevation: max(rocket.elevation, 0))
                    : camera.project(rocket)
                if let place, isAtStart || rocket.elevation > 0 {
                    drawFlame(at: place, radius: 38, color: Color(red: 1, green: 0.72, blue: 0.4),
                              strength: strength(of: index), in: context)
                }
            }
            for descent in flight.descents where flightTime >= descent.start && flightTime <= descent.landing {
                // The points are close together, so the nearest one would jump. This goes between them.
                guard let place = spot(on: descent.points, at: flightTime) else { continue }
                drawFlame(at: place, radius: 18, color: Self.mint, strength: strength(of: index), in: context)
            }
        }
    }

    /// Points to the rocket at the edge of the screen when it has flown out of the picture.
    private func drawPointer(in context: GraphicsContext, size: CGSize) {
        guard let flightTime, let rocket = scene.rocket(at: flightTime) else { return }
        // Leaves room for what is at the top and bottom of the screen.
        let area = CGRect(x: 40, y: 190, width: max(size.width - 80, 1), height: max(size.height - 460, 1))
        if let place = camera.project(rocket), CGRect(origin: .zero, size: size).contains(place) { return }

        let angle = camera.screenAngle(to: rocket)
        let (dx, dy) = (cos(angle), sin(angle))
        let reach = min(
            area.width / 2 / max(abs(dx), 0.001),
            area.height / 2 / max(abs(dy), 0.001))
        let place = CGPoint(x: area.midX + dx * reach, y: area.midY + dy * reach)

        let disc = Path(ellipseIn: CGRect(x: place.x - 23, y: place.y - 23, width: 46, height: 46))
        context.fill(disc, with: .color(.black.opacity(0.5)))
        context.stroke(disc, with: .color(.white.opacity(0.3)), lineWidth: 1)
        var arrow = Path()
        arrow.move(to: CGPoint(x: -10, y: 0))
        arrow.addLine(to: CGPoint(x: 11, y: 0))
        arrow.move(to: CGPoint(x: 3, y: -8))
        arrow.addLine(to: CGPoint(x: 11, y: 0))
        arrow.addLine(to: CGPoint(x: 3, y: 8))
        var turned = context
        turned.translateBy(x: place.x, y: place.y)
        turned.rotate(by: .radians(angle))
        turned.addFilter(.shadow(color: .launchPad, radius: 6))
        turned.stroke(arrow, with: .color(.launchPad), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
    }

    private func spot(on points: [SkyPoint], at time: TimeInterval) -> CGPoint? {
        guard let next = points.firstIndex(where: { $0.time >= time }) else { return nil }
        guard next > 0 else { return points[next].time == time ? camera.project(points[next]) : nil }
        let (before, after) = (points[next - 1], points[next])
        guard let start = camera.project(before), let end = camera.project(after), after.time > before.time else { return nil }
        let share = CGFloat((time - before.time) / (after.time - before.time))
        return CGPoint(x: start.x + (end.x - start.x) * share, y: start.y + (end.y - start.y) * share)
    }

    private func drawFlame(at place: CGPoint, radius: Double, color: Color, strength: Double, in context: GraphicsContext) {
        let gradient = Gradient(stops: [
            .init(color: .white, location: 0), .init(color: .white, location: 0.1),
            .init(color: color.opacity(0.85), location: 0.24), .init(color: color.opacity(0.25), location: 0.55),
            .init(color: color.opacity(0), location: 1)
        ])
        var context = context
        context.opacity = strength
        context.fill(
            circle(at: place, radius: radius),
            with: .radialGradient(gradient, center: place, startRadius: 0, endRadius: radius))
    }

    private func circle(at center: CGPoint, radius: Double) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
}

/// Glowing chevrons at the edge of the screen that say which way to turn, and how far.
struct TurnArrow: View {
    /// How far to turn, without a sign.
    let degrees: Double
    let isRight: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let orange = Color(red: 1, green: 0.6, blue: 0.27)

    var body: some View {
        ZStack(alignment: isRight ? .trailing : .leading) {
            LinearGradient(
                colors: [Self.orange.opacity(0.42), Self.orange.opacity(0)],
                startPoint: isRight ? .trailing : .leading, endPoint: isRight ? .leading : .trailing)
                .frame(width: 190)
            VStack(alignment: isRight ? .trailing : .leading, spacing: 0) {
                chevrons
                    .frame(width: 170, height: 150)
                    .scaleEffect(x: isRight ? -1 : 1)
                Text(verbatim: "\(Int(degrees.rounded()))°")
                    .font(.system(size: 44, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 5)
                    .padding(.horizontal, 28)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isRight ? .trailing : .leading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Points to the left.
    private var chevrons: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let phase = (timeline.date.timeIntervalSinceReferenceDate / 1.4).truncatingRemainder(dividingBy: 1)
            Canvas { context, size in
                var glowing = context
                glowing.addFilter(.shadow(color: Self.orange, radius: 11))
                glowing.drawLayer { layer in
                    for index in 0..<4 {
                        drawChevron(index, phase: phase, middle: size.height / 2, in: layer)
                    }
                }
            }
        }
    }

    /// - Parameter index: 0 for the chevron farthest from the edge, which is the faintest.
    private func drawChevron(_ index: Int, phase: Double, middle: Double, in context: GraphicsContext) {
        let order = Double(index)
        var brightness = 0.28 + 0.24 * order
        if !reduceMotion {
            // A bright spot that moves from chevron to chevron towards the edge.
            let wave = 0.5 + 0.5 * cos(2 * Double.pi * (phase - order / 4))
            brightness = 0.25 + 0.1 * order + 0.45 * wave
        }
        let x = 132 - 30 * order
        let reach = 48 - 1.5 * order
        var path = Path()
        path.move(to: CGPoint(x: x + 20, y: middle - reach))
        path.addLine(to: CGPoint(x: x - 12, y: middle))
        path.addLine(to: CGPoint(x: x + 20, y: middle + reach))
        let color = Color(red: 1, green: (236 - 8 * order) / 255, blue: (214 - 22 * order) / 255)
        context.stroke(
            path, with: .color(color.opacity(min(brightness, 1))),
            style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
    }
}

/// A strip of the compass around the direction that the camera points in, with a dot at the launch pad.
struct CompassTape: View {
    let bearing: Double
    let target: Double

    private static let names = [0: "N", 45: "NE", 90: "E", 135: "SE", 180: "S", 225: "SW", 270: "W", 315: "NW"]
    private static let pointsPerDegree = 6.4

    var body: some View {
        Canvas { context, size in
            let half = Double(size.width) / 2
            let reach = Int(half / Self.pointsPerDegree / 5) + 1
            let middle = Int((bearing / 5).rounded())
            for step in (middle - reach)...(middle + reach) {
                let angle = step * 5
                let x = half + (Double(angle) - bearing) * Self.pointsPerDegree
                let name = Self.names[(angle % 360 + 360) % 360]
                let opacity = max(1 - abs(x - half) / half, 0)
                let tick = CGRect(x: x - 0.7, y: 14, width: 1.4, height: name == nil ? 7 : 12)
                context.fill(Path(tick), with: .color(.white.opacity(opacity)))
                if let name {
                    let label: Text = Text(name).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(opacity))
                    context.draw(label, at: CGPoint(x: x, y: 30), anchor: .top)
                }
            }
            let x = half + SkyCamera.turn(from: bearing, to: target) * Self.pointsPerDegree
            if x > 5, x < size.width - 5 {
                let dot = Path(ellipseIn: CGRect(x: x - 4.5, y: 0, width: 9, height: 9))
                context.fill(dot, with: .color(.launchPad))
            }
        }
        .frame(height: 48)
        .shadow(color: .black.opacity(0.4), radius: 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The user from above, looking up, with the launch pad around them.
struct TurnRadar: View {
    /// How far to turn to face the pad, negative to the left.
    let turn: Double

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = Double(min(size.width, size.height)) / 2 - 1
            func circle(_ x: Double, _ y: Double, _ radius: Double) -> Path {
                Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            }

            let rim = circle(center.x, center.y, radius)
            context.fill(rim, with: .color(.white.opacity(0.08)))
            context.stroke(rim, with: .color(.white.opacity(0.35)), lineWidth: 1)

            var view = Path()
            view.move(to: center)
            view.addArc(center: center, radius: radius - 1, startAngle: .degrees(-106), endAngle: .degrees(-74), clockwise: false)
            view.closeSubpath()
            context.fill(view, with: .color(.white.opacity(0.45)))
            context.fill(circle(center.x, center.y, 3), with: .color(.white))

            let angle = turn * .pi / 180
            let reach = radius * 0.79
            let pad = circle(center.x + sin(angle) * reach, center.y - cos(angle) * reach, 5.5)
            context.fill(pad, with: .color(.launchPad))
        }
        .frame(width: 70, height: 70)
        .accessibilityHidden(true)
    }
}

extension Color {
    /// The launch pad in the launch path views.
    static let launchPad = Color(red: 1, green: 0.72, blue: 0.4)
}
