//
//  SpotSceneView.swift
//  Rocketry
//

import CoreImage
import CoreLocation
import SwiftUI

/// How a launch is pictured.
enum SpotSceneStyle: Equatable, Sendable {
    /// The whole flight in one picture, like a photo with an open shutter. By day it is the exhaust trail.
    case longExposure
    /// One moment, in seconds after liftoff.
    case moment(TimeInterval)
}

/// An illustration of how a launch would look from a viewing spot, with everything at its real place in the sky.
struct SpotSceneView: View {
    let launch: Launch
    let details: LaunchDetailed?
    let spot: ViewingSpot
    var style = SpotSceneStyle.longExposure
    /// For thumbnails, which need less detail.
    var isCompact = false
    @State private var picture: SpotPicture?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let input = SpotSceneInput(launch: launch, details: details, spot: spot)
        GeometryReader { proxy in
            ZStack {
                Color(RGB(0.05, 0.07, 0.14))
                if let picture {
                    image(of: picture)
                }
            }
            .task(id: "\(input.key) \(proxy.size) \(isMoving)") {
                let loaded = await SpotPicture.load(
                    input, size: proxy.size, scale: displayScale, isMoving: isMoving, isCompact: isCompact)
                if let loaded, !Task.isCancelled { picture = loaded }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(input.description)
        .accessibilityAddTraits(.isImage)
    }

    private var isMoving: Bool { style != .longExposure }

    @ViewBuilder
    private func image(of picture: SpotPicture) -> some View {
        if let front = picture.front {
            // While the long exposure is still being drawn, the end of the launch stands in for it.
            let time = momentTime
            Canvas { context, _ in
                context.withCGContext { picture.painter.drawMoment(at: time, back: picture.back, front: front, in: $0) }
            }
        } else {
            Image(decorative: picture.back, scale: displayScale).resizable()
        }
    }

    private var momentTime: TimeInterval {
        if case .moment(let time) = style { time } else { 150 }
    }
}

/// What a picture depends on, copied from the launch, so that it can be drawn in the background.
struct SpotSceneInput: Sendable {
    let spot: ViewingSpot
    let pad: CLLocationCoordinate2D
    /// Without one, only the glow at the pad is drawn.
    let path: FlightPath?
    /// Whether the launch could also fly another way than the one pictured.
    let hasOtherPath: Bool
    /// `nil` if the time of day is not set.
    let date: Date?
    /// From 0 to 1.
    let cloudCover: Double?
    /// Changes when the picture would.
    let key: String

    init(launch: Launch, details: LaunchDetailed?, spot: ViewingSpot) {
        let paths = FlightPath.paths(for: launch, details: details)
        self.spot = spot
        pad = launch.location.coordinate
        path = paths.first
        hasOtherPath = paths.count > 1
        date = launch.schedule.hasTime ? launch.net : nil
        cloudCover = launch.weather?.cloudCover

        let time = date.map { "\($0.timeIntervalSince1970)" } ?? "no time"
        let heading = path.map { "\($0.heading)" } ?? "no heading"
        let boosters = path.map { "\($0.boosters.count) \($0.boosters.first?.name ?? "")" } ?? ""
        let clouds = cloudCover.map { "\($0)" } ?? "no weather"
        key = [launch.code, spot.id, time, heading, boosters, clouds].joined(separator: " ")
    }

    /// In degrees above the horizon. Without a time it is shown at night.
    var sunAltitude: Double {
        date.map { SolarDay.sunAltitude(at: $0, coordinate: spot.coordinate) } ?? -40
    }

    /// Whether the exhaust trail stands out more than the flame.
    var isDay: Bool { sunAltitude > -3 }

    /// The sun's direction in degrees from north, with the same formula as its altitude in `SolarDay`.
    var sunBearing: Double {
        guard let date else { return 270 }
        let radians = Double.pi / 180
        let days = (date.timeIntervalSince1970 - 946_728_000) / 86_400
        let anomaly = (357.528 + 0.9856003 * days) * radians
        let longitude = (280.460 + 0.9856474 * days + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly)) * radians
        let tilt = 23.439 * radians
        let rightAscension = atan2(cos(tilt) * sin(longitude), cos(longitude))
        let declination = asin(sin(tilt) * sin(longitude))
        let hourAngle = (280.46062 + 360.98564737 * days + spot.longitude) * radians - rightAscension
        let latitude = spot.latitude * radians
        let east = -cos(declination) * sin(hourAngle)
        let north = sin(declination) * cos(latitude) - cos(declination) * sin(latitude) * cos(hourAngle)
        return atan2(east, north) / radians
    }

    var padBearing: Double { SkyPoint(time: 0, altitude: 0, above: pad, from: spot.coordinate).bearing }

    /// Describes the picture to VoiceOver.
    var description: String {
        let light = isDay ? "by day" : sunAltitude > -15 ? "in twilight" : "at night"
        let start = "Illustration of the launch \(light), seen from \(spot.name), looking \(Self.compassName(padBearing))."
        guard let path, let highest = path.climb(from: spot.coordinate, step: 10).highest, highest.elevation > 0 else {
            return start
        }
        let turn = SkyCamera.turn(from: padBearing, to: highest.bearing)
        let way = turn > 0 ? "right" : "left"
        return start + " The rocket climbs up and to the \(way), \(Int(highest.elevation.rounded())) degrees high at most."
    }

    /// Such as "northeast".
    static func compassName(_ bearing: Double) -> String {
        let names = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
        let index = Int((bearing / 45).rounded()) % names.count
        return names[index < 0 ? index + names.count : index]
    }
}

/// A finished picture, or the still parts of a moving one.
struct SpotPicture: @unchecked Sendable {
    let painter: SpotScenePainter
    /// The sky and the land, or everything if there is no front.
    let back: CGImage
    /// What stands in front of the rocket's light, such as grass.
    let front: CGImage?

    private final class Entry {
        let picture: SpotPicture
        init(_ picture: SpotPicture) { self.picture = picture }
    }

    /// `NSCache` can be used from any thread.
    nonisolated(unsafe) private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.totalCostLimit = 80_000_000
        return cache
    }()

    /// Draws the picture away from the main actor, or takes the one from before.
    static func load(
        _ input: SpotSceneInput, size: CGSize, scale: CGFloat, isMoving: Bool, isCompact: Bool
    ) async -> SpotPicture? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        let key = "\(input.key) \(size.width)x\(size.height) \(scale) \(isMoving) \(isCompact)"
        if let known = cache.object(forKey: key as NSString) { return known.picture }

        let drawn = await Task.detached(priority: .userInitiated) { () -> SpotPicture? in
            let painter = SpotScenePainter(input: input, size: size, isCompact: isCompact)
            return isMoving ? painter.layers(scale: scale) : painter.longExposure(scale: scale)
        }.value
        guard let picture = drawn else { return nil }
        let cost = picture.back.bytesPerRow * picture.back.height * (picture.front == nil ? 1 : 2)
        cache.setObject(Entry(picture), forKey: key as NSString, cost: cost)
        return picture
    }
}

/// Paints what a camera at a spot would see. The same input always gives the same picture.
///
/// Colors go from 0 to 255 and sizes are in points, with the origin at the top left.
struct SpotScenePainter: Sendable {
    let input: SpotSceneInput
    let size: CGSize
    let isCompact: Bool
    let camera: SkyCamera
    /// Where the camera faces. It can be outside 0 to 360, so that directions in the picture have no jump at north.
    let bearing: Double
    /// How much the picture shows from top to bottom, in degrees.
    let verticalAngle: Double
    let climb: [SkyPoint]

    private let burns: [SkyPoint]
    private let sunAltitude: Double
    private let sunBearing: Double
    private let light: SkyLight
    private let padBearing: Double
    /// Whether the pad itself can be seen, not only the climb.
    private let seesPad: Bool
    private let hasTallTrees: Bool
    /// The height of the horizon in the picture.
    private let horizon: Double
    /// Makes lines thinner in small pictures.
    private let zoom: Double
    /// From 0 by day to 1 at night.
    private let darkness: Double

    init(input: SpotSceneInput, size: CGSize, isCompact: Bool = false) {
        self.input = input
        self.size = size
        self.isCompact = isCompact
        let viewer = input.spot.coordinate
        climb = input.path?.climb(from: viewer) ?? []
        burns = input.path.map { path in
            path.boosters.flatMap { path.descent(of: $0, from: viewer) }
                .filter { point in path.profile.returnBurns.contains { $0.contains(point.time) } }
        } ?? []
        sunAltitude = input.sunAltitude
        sunBearing = input.sunBearing
        light = SkyLight(sunAltitude: input.sunAltitude)
        padBearing = input.padBearing
        seesPad = ViewingSpot.padName(at: input.pad).map(input.spot.padsInView.contains) ?? true
        hasTallTrees = !seesPad && (input.spot.scene == .park || input.spot.scene == .marsh)
        darkness = 1 - Self.smoothstep(-12, -3, input.sunAltitude)
        zoom = Self.clamp(Double(size.height) / 700, 0.3, 1.3)

        (bearing, verticalAngle) = Self.frame(padBearing: input.padBearing, climb: climb, size: size)
        camera = Self.levelCamera(bearing: bearing, verticalAngle: verticalAngle, size: size)
        horizon = Double(camera.project(bearing: bearing, elevation: 0)?.y ?? size.height * 0.8)
    }

    private var width: Double { Double(size.width) }
    private var height: Double { Double(size.height) }

    /// The lens that would show as much on a full-frame camera held upright, in millimeters.
    var lens: Double { 18 / tan(verticalAngle * .pi / 360) }
}

// MARK: - Framing

extension SpotScenePainter {
    /// A camera with the horizon at the bottom fifth of the picture.
    private static func levelCamera(bearing: Double, verticalAngle: Double, size: CGSize) -> SkyCamera {
        let pitch = atan(0.6 * tan(verticalAngle * .pi / 360)) * 180 / .pi
        return SkyCamera(bearing: bearing, pitch: pitch, verticalAngle: verticalAngle, size: size)
    }

    /// The narrowest view that has the pad and the first three minutes in it. If none does, the one that shows the most.
    private static func frame(padBearing: Double, climb: [SkyPoint], size: CGSize) -> (bearing: Double, verticalAngle: Double) {
        let points = climb.filter { $0.time <= 180 && Int($0.time) % 10 == 0 && $0.elevation > 0 }
        guard !points.isEmpty else { return (padBearing, 50) }

        let bounds = CGRect(x: 0.1 * size.width, y: 0.1 * size.height, width: 0.8 * size.width, height: 0.9 * size.height)
        var best = (bearing: padBearing, verticalAngle: 90.0, cost: Double.infinity)
        for angle in stride(from: 34.0, through: 90, by: 2) {
            for turn in stride(from: -60.0, through: 60, by: 2) {
                let camera = levelCamera(bearing: padBearing + turn, verticalAngle: angle, size: size)
                guard let pad = camera.project(bearing: padBearing, elevation: 0), bounds.contains(pad) else { continue }
                var (left, right, missing) = (pad.x, pad.x, 0)
                for point in points {
                    guard let place = camera.project(point) else {
                        missing += 1
                        continue
                    }
                    if !bounds.contains(place) { missing += 1 }
                    left = min(left, place.x)
                    right = max(right, place.x)
                }
                let offCenter = abs((left + right) / 2 - size.width / 2)
                let cost = Double(missing) * 10_000 + Double(offCenter)
                if cost < best.cost { best = (padBearing + turn, angle, cost) }
            }
            if best.cost < 10_000 { break }
        }
        return (best.bearing, best.verticalAngle)
    }

    /// The direction that a place in the picture shows, without a jump at north.
    private func direction(x: Double, y: Double) -> (bearing: Double, elevation: Double) {
        let seen = camera.direction(at: CGPoint(x: x, y: y))
        return (bearing + SkyCamera.turn(from: bearing, to: seen.bearing), seen.elevation)
    }
}

// MARK: - Pictures

extension SpotScenePainter {
    /// The whole flight in one picture.
    func longExposure(scale: CGFloat) -> SpotPicture? {
        let image = render(scale: scale) { context in
            drawBack(in: context)
            context.saveGState()
            context.setBlendMode(.plusLighter)
            if climb.isEmpty {
                drawPadGlow(1, in: context)
            } else if input.isDay {
                drawRocket(at: 150, in: context)
            } else {
                drawStreak(in: context)
            }
            context.restoreGState()
            drawFront(in: context)
        }
        return image.map { SpotPicture(painter: self, back: $0, front: nil) }
    }

    /// The parts of a moment that stay the same.
    func layers(scale: CGFloat) -> SpotPicture? {
        guard let back = render(scale: scale, draw: drawBack),
              let front = render(scale: scale, draw: drawFront) else { return nil }
        return SpotPicture(painter: self, back: back, front: front)
    }

    func drawMoment(at time: TimeInterval, back: CGImage, front: CGImage, in context: CGContext) {
        let bounds = CGRect(origin: .zero, size: size)
        Self.draw(back, in: bounds, context)
        context.saveGState()
        context.clip(to: bounds)
        context.setBlendMode(.plusLighter)
        if climb.isEmpty {
            drawPadGlow(1, in: context)
        } else {
            drawRocket(at: time, in: context)
        }
        context.restoreGState()
        Self.draw(front, in: bounds, context)
    }

    private func render(scale: CGFloat, draw: (CGContext) -> Void) -> CGImage? {
        let (width, height) = (Int((size.width * scale).rounded(.up)), Int((size.height * scale).rounded(.up)))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: Self.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Core Graphics starts at the bottom, unlike the rest of the app.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        draw(context)
        return context.makeImage()
    }
}

// MARK: - Sky and land

extension SpotScenePainter {
    private func drawBack(in context: CGContext) {
        // The sky is smooth, so few pixels are enough.
        let cell = isCompact ? 2.0 : 3.0
        drawPixels(from: 0, to: horizon + 2 * cell, cell: cell, in: context) { sky(bearing: $0, elevation: max($1, 0), clouds: 1) }
        drawStars(in: context)

        let ground = CGRect(x: 0, y: horizon, width: width, height: groundHeight)
        context.saveGState()
        context.clip(to: ground)
        if hasWater {
            // Ripples are finer than the sky, so in a large picture they need smaller cells to not look like blocks.
            drawPixels(from: horizon, to: height, cell: isCompact ? cell : 1.5, in: context, color: water)
        } else {
            drawGrass(from: horizon, in: context)
        }
        context.restoreGState()
        drawShore(in: context)
    }

    /// Works out the color of each cell of a coarse grid, and enlarges it to the width of the picture.
    private func drawPixels(
        from top: Double, to bottom: Double, cell: Double, in context: CGContext, color: (Double, Double) -> RGB
    ) {
        let columns = Int((width / cell).rounded(.up))
        let rows = Int(((bottom - top) / cell).rounded(.up))
        guard columns > 0, rows > 0 else { return }
        var bytes = [UInt8]()
        bytes.reserveCapacity(columns * rows * 4)
        for row in 0..<rows {
            for column in 0..<columns {
                let place = direction(x: (Double(column) + 0.5) * cell, y: top + (Double(row) + 0.5) * cell)
                // A little noise hides the steps between similar colors.
                let grain = (Self.random(Double(column), Double(row)) - 0.5) * 3
                let pixel = color(place.bearing, place.elevation) + RGB(grain, grain, grain)
                for channel in 0..<3 { bytes.append(UInt8(Self.clamp(pixel[channel], 0, 255))) }
                bytes.append(255)
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(
                width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4,
                space: Self.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
        Self.draw(image, in: CGRect(x: 0, y: top, width: Double(columns) * cell, height: Double(rows) * cell), context)
    }

    private var hasWater: Bool { !(input.spot.scene == .park && !seesPad) }

    private func sky(bearing: Double, elevation: Double, clouds: Double) -> RGB {
        let away = (bearing - sunBearing) * .pi / 180
        // 1 toward the sun and 0 away from it.
        let toSun = cos(away) * 0.5 + 0.5
        var color = mix(light.horizon, light.middle, amount: Self.smoothstep(0, 20, elevation))
        color = mix(color, light.top, amount: Self.smoothstep(14, 62, elevation))
        let glow = pow(toSun, 2.2) * exp(-abs(elevation - max(sunAltitude, 0)) / 11)
        color = mix(color, light.sun, amount: min(glow * 0.95, 1))
        if sunAltitude > -2 {
            let (height, sunHeight) = (elevation * .pi / 180, sunAltitude * .pi / 180)
            let closeness = sin(height) * sin(sunHeight) + cos(height) * cos(sunHeight) * cos(away)
            color = mix(color, RGB(255, 253, 240), amount: pow(max(closeness, 0), 260) * 0.9)
        }

        // Some clouds look better than none when the weather is not known yet.
        let cover = input.cloudCover ?? 0.25
        guard cover > 0 else { return color }
        let shape = Self.cloudNoise(bearing * 0.055 + 8, elevation * 0.21 + bearing * 0.012)
        let edge = 0.70 - 0.46 * cover
        let density = Self.smoothstep(edge, edge + 0.24, shape) * Self.smoothstep(1, 9, elevation) * min(cover * 4, 1) * clouds
        let sunlit = mix(light.horizon, light.sun, amount: toSun)
        let shaded = mix(sunlit, light.middle, amount: 0.35 - 0.2 * Self.smoothstep(0, 10, sunAltitude))
        let cloud = mix(shaded, RGB(26, 30, 50), amount: darkness)
        return mix(color, cloud, amount: density * (0.62 + 0.25 * cover))
    }

    /// The sky's reflection, broken up by ripples that get smaller toward the horizon.
    private func water(bearing: Double, elevation: Double) -> RGB {
        let depth = max(-elevation, 0.02)
        let distance = 1 / tan(depth * .pi / 180)
        let ripple = Self.cloudNoise(bearing * 0.9, distance * 2.4 + 40) - 0.5
        let mirrored = abs(depth * 1.15 + ripple * 7 * Self.smoothstep(0, 9, depth)) + 0.4
        let reflection = sky(bearing: bearing + ripple * 3, elevation: mirrored, clouds: 0.3)
        let color = mix(reflection, light.top, amount: 0.36 + 0.25 * Self.smoothstep(2, 30, depth))
        return color * (1 + ripple * 0.32)
    }

    private func drawStars(in context: CGContext) {
        let visibility = darkness * (1 - (input.cloudCover ?? 0.25) * 0.8)
        guard visibility > 0.02 else { return }
        for index in 0..<(isCompact ? 500 : 1300) {
            let i = Double(index)
            let elevation = asin(Self.random(i, 2)) * 180 / .pi
            guard let place = camera.project(bearing: Self.random(i, 1) * 360, elevation: elevation),
                  Double(place.y) < horizon else { continue }
            let brightness = (pow(Self.random(i, 3), 4) + 0.07) * Self.smoothstep(3, 25, elevation) * visibility
            let radius = (0.5 + brightness * 0.9) * max(zoom, 0.6)
            Self.fillCircle(at: place, radius: radius, RGB(235, 240, 255), alpha: brightness, in: context)
        }
    }

    /// The far shore with its lights, and the buildings that stand out from it.
    private func drawShore(in context: CGContext) {
        context.setFillColor(Self.color(light.shore))
        context.move(to: CGPoint(x: -4, y: horizon + 1))
        for x in stride(from: -4.0, through: width + 4, by: 1.5) {
            let bearing = direction(x: x, y: horizon).bearing
            var treetops = 0.10 + 0.30 * Self.cloudNoise(bearing * 2.2, 9) + 0.10 * Self.noise(bearing * 30, 2)
            if hasTallTrees {
                treetops += 0.7 + 1.2 * Self.cloudNoise(bearing * 0.8, 4) + 0.35 * Self.noise(bearing * 4, 6)
            }
            guard let top = camera.project(bearing: bearing, elevation: treetops) else { continue }
            context.addLine(to: CGPoint(x: x, y: Double(top.y)))
        }
        context.addLine(to: CGPoint(x: width + 4, y: horizon + 1))
        context.fillPath()

        guard !hasTallTrees else { return }
        let lights = 1 - Self.smoothstep(-6, 0, sunAltitude)
        if lights > 0 {
            for index in 0..<120 {
                let i = Double(index)
                let direction = (bearing: bearing - 50 + Self.random(i, 8) * 100, elevation: 0.02 + 0.12 * Self.random(i, 9))
                guard let place = camera.project(bearing: direction.bearing, elevation: direction.elevation) else { continue }
                let color = Self.random(i, 5) > 0.75 ? RGB(255, 110, 90) : RGB(255, 214, 150)
                let radius = (0.5 + 0.6 * Self.random(i, 6)) * max(zoom, 0.7)
                Self.fillCircle(at: place, radius: radius, color, alpha: 0.7 * lights, in: context)
            }
        }

        // The Vehicle Assembly Building, which is the landmark of the area.
        let assembly = CLLocationCoordinate2D(latitude: 28.5861, longitude: -80.6507)
        drawBuilding(at: assembly, width: 218, height: 160, color: mix(light.shore, light.horizon, amount: 0.12), in: context)
        if seesPad, let top = drawBuilding(at: input.pad, width: 14, height: 100, color: light.shore, in: context), lights > 0 {
            Self.drawGlow(at: top, radius: 10 * zoom + 4, RGB(255, 226, 180), alpha: 0.8 * lights, in: context)
        }
    }

    /// Draws a building at its true size, in meters, and returns where its top is. Far away it is below the horizon.
    @discardableResult
    private func drawBuilding(
        at coordinate: CLLocationCoordinate2D, width: Double, height: Double, color: RGB, in context: CGContext
    ) -> CGPoint? {
        let top = SkyPoint(time: 0, altitude: height, above: coordinate, from: input.spot.coordinate)
        guard top.elevation > 0, let place = camera.project(top) else { return nil }
        let half = atan(width / 2 / top.distance) * 180 / .pi
        guard let left = camera.project(bearing: top.bearing - half, elevation: top.elevation),
              let right = camera.project(bearing: top.bearing + half, elevation: top.elevation) else { return nil }
        let shown = max(Double(right.x - left.x), 1.2)
        context.setFillColor(Self.color(color))
        let rise = max(horizon - Double(place.y), 0) + 0.5
        context.fill(CGRect(x: Double(place.x) - shown / 2, y: Double(place.y), width: shown, height: rise))
        return place
    }
}

// MARK: - The flight

extension SpotScenePainter {
    /// A point of the flight and its place in the picture.
    private struct Mark {
        let point: CGPoint
        let sky: SkyPoint
        var time: TimeInterval { sky.time }
    }

    /// The points above the horizon, or above the trees.
    private func placed(_ points: [SkyPoint]) -> [Mark] {
        points.compactMap { point in
            guard point.elevation >= lowestVisible else { return nil }
            return camera.project(point).map { Mark(point: $0, sky: point) }
        }
    }

    private var lowestVisible: Double { hasTallTrees ? 1.6 : 0 }
    private var separation: TimeInterval { input.path?.separation ?? 150 }
    /// In the hour or so when the ground is dark while the exhaust high up is still in sunlight.
    private var isPlumeSunlit: Bool { sunAltitude < -3 && sunAltitude > -15 }

    /// How bright the flame is. The second stage has one engine.
    private func brightness(at time: TimeInterval) -> Double {
        time < separation ? 1 : max(0, 0.62 - (time - separation) / 420)
    }

    /// The glow in the haze around the pad at liftoff.
    private func drawPadGlow(_ strength: Double, in context: CGContext) {
        guard let place = camera.project(bearing: padBearing, elevation: lowestVisible) else { return }
        let strength = strength * (1 - 0.75 * Self.smoothstep(-8, 4, sunAltitude))
        Self.drawGlow(at: place, radius: height * 0.42, RGB(250, 150, 84), alpha: 0.30 * strength, in: context)
        Self.drawGlow(at: place, radius: height * 0.13, RGB(255, 180, 104), alpha: 0.55 * strength, in: context)
    }

    /// A long exposure at night: the flame draws its own path, and lights the haze and the water.
    private func drawStreak(in context: CGContext) {
        let marks = placed(climb)
        guard let first = marks.first else { return }
        // From far away the rocket is already high when it comes into view.
        if first.time < 60 { drawPadGlow(first.time < 15 ? 1 : 0.5, in: context) }
        if isPlumeSunlit { drawPlume(at: 190, in: context) }

        for (blur, width, alpha) in [(8.0, 16.0, 0.30), (2.5, 7.0, 0.5)] {
            drawBlurred(radius: blur * zoom, in: context) { layer in
                strokeLine(marks, in: layer, width: { _ in width * zoom }) { mark in
                    (RGB(255, 150, 64), alpha * brightness(at: mark.time))
                }
            }
        }
        strokeLine(marks, in: context, width: { mark in
            let nearness = min(1, 14 / (mark.sky.distance / 1000 + 10).squareRoot())
            return zoom * (1 + 3 * nearness * brightness(at: mark.time))
        }, color: { mark in
            (mark.time < separation ? RGB(255, 226, 176) : RGB(255, 220, 215), brightness(at: mark.time))
        })
        strokeLine(placed(burns), in: context, width: { _ in 1.9 * zoom }) { _ in (RGB(255, 196, 130), 0.85) }
        drawReflection(of: marks.filter { $0.time <= separation }.map(\.point), strength: 1, in: context)
    }

    /// The rocket at one moment, with its exhaust.
    private func drawRocket(at time: TimeInterval, in context: CGContext) {
        guard let path = input.path else { return }
        let time = min(max(time, 0), path.duration)
        let viewer = input.spot.coordinate
        if isPlumeSunlit { drawPlume(at: time, in: context) }
        if input.isDay { drawTrail(at: time, path: path, in: context) }

        guard let now = placed([path.climbPoint(at: time, from: viewer)]).first else { return }
        if time < 25, seesPad { drawPadGlow(1 - time / 25, in: context) }
        let flame = brightness(at: time)
        if !input.isDay {
            let length = max(4, time * 0.03)
            let tail = placed(climb.filter { $0.time > time - length && $0.time < time }) + [now]
            strokeLine(tail, in: context, width: { _ in 2.6 * zoom * flame }) { mark in
                (RGB(255, 196, 120), 0.8 * flame * Self.clamp(1 - (time - mark.time) / length, 0, 1))
            }
            Self.drawGlow(at: now.point, radius: 95 * zoom * flame, RGB(255, 150, 80), alpha: 0.30 * flame, in: context)
            if time < separation {
                let (x, y) = (Double(now.point.x), Double(now.point.y))
                drawReflection(of: [CGPoint(x: x, y: y + 14 * zoom), CGPoint(x: x, y: y - 14 * zoom)], strength: 1.3, in: context)
            }
        }
        let halo = input.isDay ? RGB(255, 178, 70) : RGB(255, 190, 110)
        let radius = 26 * zoom * (0.4 + 0.6 * flame) * (input.isDay ? 0.55 : 1)
        // By day light on light would only turn white.
        if input.isDay { context.setBlendMode(.normal) }
        Self.drawGlow(at: now.point, radius: radius, halo, alpha: 0.95, in: context)
        Self.drawGlow(at: now.point, radius: 8 * zoom * (0.5 + 0.5 * flame), RGB(255, 250, 235), alpha: 1, in: context)
        guard path.profile.returnBurns.contains(where: { $0.contains(time) }) else { return }
        for booster in path.boosters {
            // The points are two seconds apart.
            let place = path.descent(of: booster, from: viewer).first { $0.time >= time }
            for mark in placed(place.map { [$0] } ?? []) {
                Self.drawGlow(at: mark.point, radius: 12 * zoom, RGB(255, 206, 150), alpha: 0.9, in: context)
            }
        }
    }

    /// The white trail that is left by day in the thick air of the first two and a half minutes. It widens as it drifts.
    private func drawTrail(at time: TimeInterval, path: FlightPath, in context: CGContext) {
        let color = mix(RGB(238, 206, 196), RGB(255, 255, 255), amount: Self.smoothstep(-2, 8, sunAltitude))
        let points = stride(from: 0, through: min(time, 150), by: 0.75).map { path.climbPoint(at: $0, from: input.spot.coordinate) }
        context.saveGState()
        context.setBlendMode(.normal)
        context.clip(to: CGRect(x: 0, y: 0, width: width, height: horizon))
        for (index, mark) in placed(points).enumerated() {
            let age = time - mark.time
            let spread = 40 + 2.2 * age // meters
            let radius = max(atan(spread / mark.sky.distance) * camera.focalLength, 1.1 * zoom)
            let drift = min(radius, 6 * zoom) * 0.8
            let x = Double(mark.point.x) + (Self.random(Double(index), 61) - 0.5) * drift
            let y = Double(mark.point.y) + (Self.random(Double(index), 62) - 0.5) * drift
            let alpha = 0.62 * (1 - 0.55 * Self.smoothstep(95, 150, mark.time)) * max(0.35, 1 - age / 500)
            Self.drawGlow(at: CGPoint(x: x, y: y), radius: radius * 2.1, color, alpha: alpha, in: context)
        }
        context.restoreGState()
    }

    /// The exhaust above 60 kilometers, where it spreads into a wide fan because there is hardly any air.
    private func drawPlume(at time: TimeInterval, in context: CGContext) {
        let light = Self.smoothstep(3, 5, -sunAltitude) * (1 - Self.smoothstep(12, 15, -sunAltitude))
        for mark in placed(climb.filter { $0.altitude > 60_000 && $0.time <= time }) {
            let age = time - mark.time
            guard age < 170 else { continue }
            let spread = 1500 + 800 * age // meters
            let radius = atan(spread / mark.sky.distance) * camera.focalLength * 1.7
            let alpha = 0.24 * light * pow(1 - age / 170, 2) / (1 + age * 0.09)
            Self.drawGlow(at: mark.point, radius: radius, RGB(150, 190, 240), alpha: alpha, in: context)
        }
    }

    /// The broken reflection of a light on the water below it.
    /// - Parameter points: The light, from low to high.
    private func drawReflection(of points: [CGPoint], strength: Double, in context: CGContext) {
        guard hasWater, points.count > 1 else { return }
        let strength = strength * (1 - 0.7 * Self.smoothstep(-8, 2, sunAltitude))
        var next = 1
        for y in stride(from: horizon + 1, to: height, by: 1.6) {
            let mirrored = horizon - (y - horizon) / 0.92
            while next < points.count, Double(points[next].y) > mirrored { next += 1 }
            guard next < points.count else { return }
            let (low, high) = (points[next - 1], points[next])
            let share = Self.clamp((Double(low.y) - mirrored) / max(Double(low.y - high.y), 0.01), 0, 1)
            // From 0 at the horizon to 1 at the viewer.
            let nearness = (y - horizon) / (height - horizon)
            let row = y.rounded(.down)
            let sway = (Self.random(row, 1) - 0.5) * (6 + 30 * nearness) * zoom
            let glint = (9 + 26 * nearness) * zoom * (0.6 + 0.8 * Self.random(row, 2))
            let alpha = 0.42 * (1 - nearness * 0.6) * strength * (0.5 + 0.7 * Self.random(row, 3))
            let x = Double(low.x) + Double(high.x - low.x) * share + sway
            context.setFillColor(Self.color(RGB(255, 160, 80), alpha: alpha))
            context.fill(CGRect(x: x - glint / 2, y: y, width: glint, height: 1.7))
        }
    }

    /// Draws a line piece by piece, since its color and width change along the way.
    ///
    /// The pieces need flat ends. Their light adds up, so round ones would overlap and turn the color yellow.
    private func strokeLine(
        _ marks: [Mark], in context: CGContext, width: (Mark) -> Double, color: (Mark) -> (color: RGB, alpha: Double)
    ) {
        for (start, end) in zip(marks, marks.dropFirst()) where end.time > start.time && end.time - start.time < 3 {
            let (tint, alpha) = color(end)
            guard alpha > 0 else { continue }
            context.setStrokeColor(Self.color(tint, alpha: alpha))
            context.setLineWidth(width(end))
            context.move(to: start.point)
            context.addLine(to: end.point)
            context.strokePath()
        }
    }

    /// Draws on a layer of its own and blurs all of it at once.
    private func drawBlurred(radius: Double, in context: CGContext, draw: (CGContext) -> Void) {
        let drawn = render(scale: 1) { layer in
            layer.setBlendMode(.plusLighter)
            draw(layer)
        }
        guard let layer = drawn else { return }
        let sharp = CIImage(cgImage: layer)
        let blurred = sharp.clampedToExtent().applyingGaussianBlur(sigma: radius)
        guard let image = Self.blurContext.createCGImage(blurred, from: sharp.extent) else { return }
        Self.draw(image, in: CGRect(origin: .zero, size: CGSize(width: layer.width, height: layer.height)), context)
    }

    /// Without color management, so that the colors stay as they were drawn.
    private static let blurContext = CIContext(options: [.workingColorSpace: NSNull()])
}

// MARK: - Foreground

extension SpotScenePainter {
    /// How far the ground reaches down from the horizon.
    private var groundHeight: Double { height - horizon }
    /// Whether the pad is in the left half. Tall things stand on the other side.
    private var isPadOnLeft: Bool { Double(camera.project(bearing: padBearing, elevation: 0)?.x ?? 0) < width / 2 }

    /// Counts from the side the pad is on, from 0 to 1.
    private func across(_ share: Double) -> Double { width * (isPadOnLeft ? share : 1 - share) }

    /// Things close by are almost black at night, and take on a little of the sky's color.
    private func nearColor(_ sky: Double = 0) -> CGColor {
        let dark = mix(RGB(5, 6, 11), RGB(38, 46, 40), amount: Self.smoothstep(-6, 10, sunAltitude))
        return Self.color(mix(dark, light.horizon, amount: sky))
    }

    private func drawFront(in context: CGContext) {
        switch input.spot.scene {
        case .lagoon: break
        case .marsh: drawReeds(in: context)
        case .bridge: drawRailing(in: context)
        case .pier: drawPier(in: context)
        case .city: drawRoofs(in: context)
        case .beach: drawBeach(in: context)
        case .park:
            if hasWater { drawGrass(from: horizon + groundHeight * 0.52, in: context) }
            drawPalm(x: across(0.90), y: horizon + groundHeight * 0.70, height: height * 0.30, in: context)
            drawPalm(x: across(0.99), y: horizon + groundHeight * 0.74, height: height * 0.22, in: context)
        }
    }

    private func drawGrass(from top: Double, in context: CGContext) {
        let day = Self.smoothstep(-8, 10, sunAltitude)
        let far = Self.color(mix(RGB(11, 14, 20), RGB(88, 112, 72), amount: day))
        let near = Self.color(mix(RGB(5, 7, 11), RGB(52, 74, 44), amount: day))
        guard let gradient = CGGradient(colorsSpace: Self.colorSpace, colors: [far, near] as CFArray, locations: [0, 1]) else { return }
        // At the horizon the ground is level.
        let bumps = top > horizon + 2 ? zoom : 0
        context.saveGState()
        context.move(to: CGPoint(x: 0, y: height))
        for x in stride(from: 0.0, through: width + 3, by: 3) {
            let bump = Self.noise(x * 0.012, 3) * 8 + Self.noise(x * 0.4, 3) * 1.5
            context.addLine(to: CGPoint(x: x, y: top + bump * bumps))
        }
        context.addLine(to: CGPoint(x: width + 3, y: height))
        context.closePath()
        context.clip()
        context.drawLinearGradient(
            gradient, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: height), options: .drawsAfterEndLocation)
        context.restoreGState()
    }

    private func drawReeds(in context: CGContext) {
        context.saveGState()
        context.setLineCap(.round)
        for index in 0..<(isCompact ? 130 : 260) {
            let i = Double(index)
            let x = Self.random(i, 21) * width * 1.04 - 0.02 * width
            // Higher at the sides, which frames the view.
            let side = abs(x / width - 0.5) * 2
            let tallness = (0.16 + 0.38 * Self.random(i, 22) * (0.35 + 0.65 * side)) * (0.8 + 0.4 * Self.noise(x * 0.03 / zoom, 5))
            let length = groundHeight * tallness
            let lean = (Self.random(i, 23) - 0.5) * length * 0.5
            let tip = CGPoint(x: x + lean, y: height - length)
            context.setStrokeColor(nearColor(0.10 * Self.random(i, 24)))
            context.setLineWidth((1 + 1.3 * Self.random(i, 25)) * zoom)
            context.move(to: CGPoint(x: x, y: height + 2))
            context.addQuadCurve(to: tip, control: CGPoint(x: x, y: height - length * 0.6))
            context.strokePath()
            // Some have a head.
            guard Self.random(i, 26) > 0.86 else { continue }
            context.setLineWidth(3.6 * zoom)
            context.move(to: CGPoint(x: x + lean * 0.62, y: height - length * 0.86))
            context.addLine(to: tip)
            context.strokePath()
        }
        context.restoreGState()
    }

    private func drawRailing(in context: CGContext) {
        let top = height - groundHeight * 0.34
        context.setFillColor(nearColor(0.05))
        context.fill(CGRect(x: 0, y: height - groundHeight * 0.07, width: width, height: groundHeight * 0.07))
        context.fill(CGRect(x: 0, y: top, width: width, height: 3.6 * zoom))
        context.fill(CGRect(x: 0, y: top + groundHeight * 0.13, width: width, height: 1.6 * zoom))
        for post in 0..<8 {
            let x = width * (Double(post) + 0.4) / 7.5
            context.fill(CGRect(x: x, y: top, width: 2.6 * zoom, height: height - top))
        }
    }

    private func drawPier(in context: CGContext) {
        let far = CGPoint(x: across(0.80), y: horizon + groundHeight * 0.10)
        let near = CGPoint(x: across(1.02), y: horizon + groundHeight * 0.52)
        func along(_ share: Double) -> (x: Double, y: Double) {
            (Double(far.x) + Double(near.x - far.x) * share, Double(far.y) + Double(near.y - far.y) * share)
        }
        context.setFillColor(nearColor(0.04))
        context.setStrokeColor(nearColor(0.04))
        context.move(to: far)
        context.addLine(to: near)
        context.addLine(to: CGPoint(x: Double(near.x), y: Double(near.y) + groundHeight * 0.10))
        context.addLine(to: CGPoint(x: Double(far.x), y: Double(far.y) + groundHeight * 0.018))
        context.fillPath()

        for post in 0..<9 {
            // They look closer together farther away.
            let share = pow(Double(post) / 8, 1.8)
            let scale = 0.16 + 0.84 * share
            let (x, y) = along(share)
            context.setLineWidth(5 * zoom * scale)
            context.move(to: CGPoint(x: x, y: y - groundHeight * 0.13 * scale))
            context.addLine(to: CGPoint(x: x, y: y + groundHeight * 0.36 * scale))
            context.strokePath()
        }
        context.setLineWidth(1.6 * zoom)
        context.move(to: CGPoint(x: Double(far.x), y: Double(far.y) - groundHeight * 0.13 * 0.16))
        context.addLine(to: CGPoint(x: Double(near.x), y: Double(near.y) - groundHeight * 0.13))
        context.strokePath()
    }

    private func drawRoofs(in context: CGContext) {
        let lights = 1 - Self.smoothstep(-6, 0, sunAltitude)
        for index in 0..<9 {
            let i = Double(index)
            let x = width * (i - 0.3) / 8.2
            let house = CGSize(width: width * (0.10 + 0.05 * Self.random(i, 31)), height: groundHeight * (0.22 + 0.34 * Self.random(i, 32)))
            let (across, top) = (Double(house.width), height - Double(house.height))
            context.setFillColor(nearColor(0.03 + 0.05 * Self.random(i, 33)))
            context.fill(CGRect(x: x, y: top, width: across, height: height - top))
            if Self.random(i, 34) > 0.5 {
                context.fill(CGRect(x: x + across * 0.2, y: top - groundHeight * 0.05, width: across * 0.22, height: groundHeight * 0.06))
            }
            guard lights > 0 else { continue }
            context.setFillColor(Self.color(RGB(255, 206, 140), alpha: 0.5 * lights))
            for row in 0..<5 {
                for column in 0..<4 where Self.random(i * 7 + Double(column), Double(row) + 40) > 0.62 {
                    let windowX = x + across * (0.14 + 0.2 * Double(column))
                    let windowY = top + groundHeight * (0.06 + 0.1 * Double(row))
                    context.fill(CGRect(x: windowX, y: windowY, width: across * 0.09, height: groundHeight * 0.035))
                }
            }
        }
    }

    private func drawPalm(x: Double, y: Double, height: Double, in context: CGContext) {
        let side = isPadOnLeft ? 1.0 : -1.0
        let (crownX, crownY) = (x - side * height * 0.10, y - height)
        let crown = CGPoint(x: crownX, y: crownY)
        context.saveGState()
        context.setLineCap(.round)
        context.setStrokeColor(nearColor())
        context.setLineWidth(height * 0.032)
        context.move(to: CGPoint(x: x, y: y))
        context.addQuadCurve(to: crown, control: CGPoint(x: x + side * height * 0.02, y: y - height * 0.55))
        context.strokePath()

        for index in 0..<13 {
            let i = Double(index)
            let angle = (-205 + i * 19.5 + Self.random(i, 51) * 9) * .pi / 180
            let length = height * (0.34 + 0.10 * Self.random(i, 52))
            let (sideways, upward) = (cos(angle) * length, sin(angle) * length * 0.62)
            let (bendX, bendY) = (crownX + sideways * 0.55, crownY + upward - length * 0.10)
            let (endX, endY) = (crownX + sideways, crownY + upward + length * 0.34)
            context.setLineWidth(height * 0.011)
            context.move(to: crown)
            context.addQuadCurve(to: CGPoint(x: endX, y: endY), control: CGPoint(x: bendX, y: bendY))
            context.strokePath()

            // The leaflets hang from the curve.
            context.setLineWidth(height * 0.007)
            for leaflet in 1...11 {
                let t = Double(leaflet) / 11
                let (a, b, c) = ((1 - t) * (1 - t), 2 * (1 - t) * t, t * t)
                let leafX = a * crownX + b * bendX + c * endX
                let leafY = a * crownY + b * bendY + c * endY
                let drop = length * 0.30 * sin(.pi * (0.15 + 0.8 * t))
                context.move(to: CGPoint(x: leafX, y: leafY))
                context.addLine(to: CGPoint(x: leafX + cos(angle) * drop * 0.35, y: leafY + drop))
            }
            context.strokePath()
        }
        context.restoreGState()
    }

    /// Sand, foam and a wave. They run along the coast, so they lead to where the coast meets the horizon.
    private func drawBeach(in context: CGContext) {
        let day = Self.smoothstep(-10, 10, sunAltitude)
        let foam = mix(RGB(92, 100, 124), RGB(246, 250, 250), amount: day)
        let wet = mix(RGB(15, 17, 27), RGB(150, 142, 126), amount: day)
        let sand = mix(RGB(20, 21, 30), RGB(206, 190, 158), amount: day)
        fillLand(from: 9, Self.color(foam, alpha: 0.55), in: context)
        fillLand(from: 8, Self.color(wet), in: context)
        fillLand(from: 5, Self.color(sand), in: context)

        let wave = shoreline(offset: 15)
        context.saveGState()
        context.setLineCap(.round)
        context.setStrokeColor(Self.color(foam, alpha: 0.4))
        for (index, (start, end)) in zip(wave, wave.dropFirst()).enumerated() {
            guard Double(end.y) > horizon, Self.random(Double(index / 2), 15) > 0.45 else { continue }
            context.setLineWidth(0.4 + 3 * Self.smoothstep(horizon, height, Double(end.y)) * zoom)
            context.move(to: start)
            context.addLine(to: end)
            context.strokePath()
        }
        context.restoreGState()
    }

    /// Which way the coast runs, in degrees. It turns at Cape Canaveral.
    private var coastBearing: Double { (28.1..<28.5).contains(input.spot.latitude) ? 354 : 334 }

    /// A line on the ground along the coast, some meters toward the sea from the viewer, from south to north.
    private func shoreline(offset: Double) -> [CGPoint] {
        (-60...60).compactMap { step in
            let share = Double(step) / 60
            let distance = share * share * share * 4000
            let sway = min(3, 1 + abs(distance) * 0.02)
            let away = offset + (Self.noise(distance * 0.08 + 50, offset) - 0.5) * sway
            let bearing = coastBearing + atan2(away, distance) * 180 / .pi
            let eyeHeight = 3.0
            return camera.project(bearing: bearing, elevation: -atan(eyeHeight / hypot(distance, away)) * 180 / .pi)
        }
    }

    /// Fills everything on the land side of a line along the coast.
    private func fillLand(from offset: Double, _ color: CGColor, in context: CGContext) {
        let line = shoreline(offset: offset).filter { Double($0.y) >= horizon }
        guard line.count > 1, let first = line.first, let last = line.last else { return }
        // The land is to the west, which is on the left when looking north.
        let looksNorth = cos((bearing - coastBearing) * .pi / 180) > 0
        let edge = looksNorth ? -4 * width : 5 * width
        let below = 2 * height
        context.setFillColor(color)
        context.addLines(between: line)
        if last.y > first.y {
            context.addLine(to: CGPoint(x: Double(last.x), y: max(Double(last.y), below)))
            context.addLine(to: CGPoint(x: edge, y: below))
            context.addLine(to: CGPoint(x: edge, y: Double(first.y)))
        } else {
            context.addLine(to: CGPoint(x: edge, y: Double(last.y)))
            context.addLine(to: CGPoint(x: edge, y: below))
            context.addLine(to: CGPoint(x: Double(first.x), y: max(Double(first.y), below)))
        }
        context.fillPath()
    }
}

// MARK: - Tools

extension SpotScenePainter {
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private static func color(_ color: RGB, alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: color.x / 255, green: color.y / 255, blue: color.z / 255, alpha: alpha)
    }

    /// Draws an image the right way up although the origin is at the top.
    private static func draw(_ image: CGImage, in rect: CGRect, _ context: CGContext) {
        context.saveGState()
        context.interpolationQuality = .high
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private static func fillCircle(at center: CGPoint, radius: Double, _ color: RGB, alpha: Double, in context: CGContext) {
        context.setFillColor(Self.color(color, alpha: alpha))
        let corner = CGPoint(x: Double(center.x) - radius, y: Double(center.y) - radius)
        context.fillEllipse(in: CGRect(origin: corner, size: CGSize(width: 2 * radius, height: 2 * radius)))
    }

    /// A soft light that fades out toward its edge.
    private static func drawGlow(at center: CGPoint, radius: Double, _ color: RGB, alpha: Double, in context: CGContext) {
        guard radius > 0, alpha > 0 else { return }
        let colors = [1, 0.32, 0.08, 0].map { Self.color(color, alpha: alpha * $0) }
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: [0, 0.3, 0.6, 1]) else { return }
        context.drawRadialGradient(
            gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double { min(max(value, low), high) }

    /// From 0 at the start to 1 at the end.
    private static func smoothstep(_ start: Double, _ end: Double, _ value: Double) -> Double {
        let share = clamp((value - start) / (end - start), 0, 1)
        return share * share * (3 - 2 * share)
    }

    /// Looks random, but is always the same for the same numbers. From 0 to 1.
    private static func random(_ x: Double, _ y: Double) -> Double {
        let value = sin(x * 127.1 + y * 311.7) * 43758.5453
        return value - value.rounded(.down)
    }

    /// Random values with smooth changes between them.
    private static func noise(_ x: Double, _ y: Double) -> Double {
        let (column, row) = (x.rounded(.down), y.rounded(.down))
        let (u, v) = (x - column, y - row)
        let across = u * u * (3 - 2 * u)
        let down = v * v * (3 - 2 * v)
        let top = random(column, row) * (1 - across) + random(column + 1, row) * across
        let bottom = random(column, row + 1) * (1 - across) + random(column + 1, row + 1) * across
        return top * (1 - down) + bottom * down
    }

    /// Noise with finer and finer detail, like clouds and ripples.
    private static func cloudNoise(_ x: Double, _ y: Double) -> Double {
        var (x, y, strength, sum) = (x, y, 0.5, 0.0)
        for _ in 0..<5 {
            sum += strength * noise(x, y)
            x = x * 2.03 + 7
            y = y * 2.03 + 3
            strength /= 2
        }
        return sum
    }
}

/// The colors of the sky and the far shore for a height of the sun, blended between a few measured by eye.
private struct SkyLight: Sendable {
    let top: RGB
    let middle: RGB
    let horizon: RGB
    /// Toward the sun.
    let sun: RGB
    let shore: RGB

    init(sunAltitude: Double) {
        let stages: [(altitude: Double, colors: [RGB])] = [
            (-16, [RGB(4, 7, 18), RGB(10, 16, 38), RGB(34, 40, 68), RGB(60, 50, 70), RGB(7, 10, 18)]),
            (-9, [RGB(10, 17, 46), RGB(34, 44, 92), RGB(128, 98, 124), RGB(222, 124, 84), RGB(18, 22, 38)]),
            (-4, [RGB(20, 32, 78), RGB(74, 86, 146), RGB(214, 150, 158), RGB(255, 158, 82), RGB(27, 32, 54)]),
            (1, [RGB(44, 78, 140), RGB(122, 142, 186), RGB(244, 196, 160), RGB(255, 202, 120), RGB(41, 52, 67)]),
            (10, [RGB(38, 92, 168), RGB(104, 158, 214), RGB(196, 220, 236), RGB(255, 250, 235), RGB(60, 79, 85)])
        ]
        let next = stages.firstIndex { $0.altitude >= sunAltitude } ?? stages.count
        let after = stages[min(next, stages.count - 1)]
        let before = stages[max(next - 1, 0)]
        let span = after.altitude - before.altitude
        let share = span > 0 ? (sunAltitude - before.altitude) / span : 0
        let colors = zip(before.colors, after.colors).map { mix($0, $1, amount: share) }
        (top, middle, horizon, sun, shore) = (colors[0], colors[1], colors[2], colors[3], colors[4])
    }
}
