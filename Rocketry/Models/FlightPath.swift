//
//  FlightPath.swift
//  Rocketry
//

import CoreLocation

/// Where a launch is expected to fly, estimated from its rocket and direction.
///
/// Flight paths are not published, so this takes the altitudes and distances measured on earlier flights
/// of the same kind and lays them out in the direction of the launch's orbit.
struct FlightPath: Sendable {
    let pad: CLLocationCoordinate2D
    /// The direction of flight in degrees, clockwise from north.
    let heading: Double
    let profile: FlightProfile
    let boosters: [BoosterReturn]

    /// When the first stage separates, in seconds after liftoff.
    var separation: TimeInterval { profile.separation }
    /// When the rocket has reached orbit.
    var duration: TimeInterval { profile.climb.duration }

    /// The rocket's way across the sky, from liftoff to orbit.
    func climb(from viewer: CLLocationCoordinate2D, step: TimeInterval = 2) -> [SkyPoint] {
        profile.climb.times(step: step).map { climbPoint(at: $0, from: viewer) }
    }

    func climbPoint(at time: TimeInterval, from viewer: CLLocationCoordinate2D) -> SkyPoint {
        let (altitude, downrange) = profile.climb.position(at: time)
        return SkyPoint(time: time, altitude: altitude, above: pad.destination(distance: downrange, bearing: heading), from: viewer)
    }

    /// A booster's way back, from separation to landing.
    func descent(of booster: BoosterReturn, from viewer: CLLocationCoordinate2D, step: TimeInterval = 2) -> [SkyPoint] {
        guard let track = profile.descent else { return [] }
        return track.times(step: step).map { time in
            let (altitude, downrange) = track.position(at: time)
            return SkyPoint(time: time, altitude: altitude, above: place(of: booster, at: time, downrange: downrange, on: track), from: viewer)
        }
    }

    /// Where a booster lands.
    func landingPlace(of booster: BoosterReturn) -> CLLocationCoordinate2D? {
        guard let track = profile.descent else { return nil }
        return place(of: booster, at: track.duration, downrange: track.position(at: track.duration).downrange, on: track)
    }

    private func place(
        of booster: BoosterReturn, at time: TimeInterval, downrange: Double, on track: FlightTrack
    ) -> CLLocationCoordinate2D {
        switch booster.site {
        case .ship(let distance):
            // The measured flight went to a ship at another distance, so the way there is stretched to fit.
            let start = track.position(at: track.start).downrange
            let end = track.position(at: track.duration).downrange
            guard let distance, end > start else { return pad.destination(distance: downrange, bearing: heading) }
            let stretched = start + (downrange - start) * (distance - start) / (end - start)
            return pad.destination(distance: stretched, bearing: heading)
        case .ground(let zone):
            // The measured flight ended at the pad. The rest of the way to the zone is added little by little.
            let progress = (time - track.start) / (track.duration - track.start)
            let place = pad.destination(distance: downrange, bearing: heading)
            return CLLocationCoordinate2D(
                latitude: place.latitude + (zone.latitude - pad.latitude) * progress,
                longitude: place.longitude + (zone.longitude - pad.longitude) * progress)
        }
    }
}

/// A booster that is planned to land.
struct BoosterReturn: Sendable {
    enum Site: Sendable {
        case ground(CLLocationCoordinate2D)
        /// A ship downrange. The distance from the pad is in meters, if it is known.
        case ship(distance: Double?)
    }

    /// The name of the ship or landing zone, such as "LZ-40".
    let name: String?
    let site: Site

    var isOnGround: Bool {
        if case .ground = site { true } else { false }
    }
}

/// A place in the sky at some time of the flight, as seen by a viewer.
struct SkyPoint: Sendable {
    /// Seconds after liftoff.
    let time: TimeInterval
    /// Meters above the ground.
    let altitude: Double
    /// Degrees clockwise from north.
    let bearing: Double
    /// Degrees above the horizon, negative below it.
    let elevation: Double
    /// Meters from the viewer, in a straight line.
    let distance: Double

    init(time: TimeInterval, altitude: Double, above place: CLLocationCoordinate2D, from viewer: CLLocationCoordinate2D) {
        self.time = time
        self.altitude = altitude

        let radians = Double.pi / 180
        let radius = 6_371_000.0
        let (viewerLatitude, placeLatitude) = (viewer.latitude * radians, place.latitude * radians)
        let turn = (place.longitude - viewer.longitude) * radians
        // The place in a frame at the Earth's center whose axes point east, north and up at the viewer.
        let reach = radius + max(altitude, 0)
        let east = reach * cos(placeLatitude) * sin(turn)
        let north = reach * (sin(placeLatitude) * cos(viewerLatitude) - cos(placeLatitude) * sin(viewerLatitude) * cos(turn))
        let up = reach * (sin(placeLatitude) * sin(viewerLatitude) + cos(placeLatitude) * cos(viewerLatitude) * cos(turn))
            - (radius + Self.eyeHeight)

        bearing = (atan2(east, north) / radians + 360).truncatingRemainder(dividingBy: 360)
        elevation = atan2(up, hypot(east, north)) / radians
        distance = (east * east + north * north + up * up).squareRoot()
    }

    private static let eyeHeight = 3.0
}

extension [SkyPoint] {
    /// The first point above the horizon, or `nil` if the rocket stays below it.
    var firstVisible: SkyPoint? { first { $0.elevation > 0 } }

    var highest: SkyPoint? { self.max { $0.elevation < $1.elevation } }
}

/// Altitude and distance over time, as measured on a flight.
struct FlightTrack: Sendable {
    /// Seconds after liftoff, kilometers up and kilometers downrange, in order of time.
    private let samples: [(time: Double, altitude: Double, downrange: Double)]

    init(_ samples: [(time: Double, altitude: Double, downrange: Double)]) {
        self.samples = samples
    }

    var start: TimeInterval { samples[0].time }
    /// The time of the last sample.
    var duration: TimeInterval { samples[samples.count - 1].time }

    func times(step: TimeInterval) -> [TimeInterval] {
        Array(stride(from: start, to: duration, by: step)) + [duration]
    }

    /// The altitude and distance from the pad in meters, on a smooth curve through the samples.
    func position(at time: TimeInterval) -> (altitude: Double, downrange: Double) {
        let time = min(max(time, start), duration)
        let next = max(samples.firstIndex { $0.time >= time } ?? 0, 1)
        let (p0, p1) = (samples[next - 1], samples[next])
        let (before, after) = (samples[max(next - 2, 0)], samples[min(next + 1, samples.count - 1)])
        let span = p1.time - p0.time
        let s = (time - p0.time) / span

        func curve(_ value: (_ sample: (time: Double, altitude: Double, downrange: Double)) -> Double) -> Double {
            let slope0 = (value(p1) - value(before)) / (p1.time - before.time) * span
            let slope1 = (value(after) - value(p0)) / (after.time - p0.time) * span
            let (s2, s3) = (s * s, s * s * s)
            return (2 * s3 - 3 * s2 + 1) * value(p0) + (s3 - 2 * s2 + s) * slope0
                + (3 * s2 - 2 * s3) * value(p1) + (s3 - s2) * slope1
        }
        return (max(curve { $0.altitude }, 0) * 1000, curve { $0.downrange } * 1000)
    }
}

/// How a kind of launch climbs, and how its booster comes back.
///
/// The numbers were read off webcasts. The distances are worked out from altitude and speed.
struct FlightProfile: Sendable {
    let climb: FlightTrack
    let descent: FlightTrack?
    let separation: TimeInterval
    /// When the returning booster fires its engines, which is when it can be seen at night.
    let returnBurns: [ClosedRange<TimeInterval>]
    /// Whether the numbers come from another rocket.
    var isBorrowed = false

    /// Any rocket without measurements of its own. Rockets climb alike in the first minutes.
    static let other: FlightProfile = {
        var profile = FlightProfile(climb: shipLanding.climb, descent: nil, separation: shipLanding.separation, returnBurns: [])
        profile.isBorrowed = true
        return profile
    }()

    /// Falcon 9 to low orbit with a landing at sea: Starlink 15-18, October 2026.
    static let shipLanding = FlightProfile(
        climb: FlightTrack([
            (0, 0, 0), (20, 0.6, 0.1), (40, 2.9, 1.5), (60, 7.7, 4), (80, 14.5, 9), (100, 23.5, 20), (120, 35.1, 38),
            (140, 50.4, 66), (160, 69, 104), (180, 85.7, 146), (200, 100, 189), (220, 112, 236), (240, 123, 286),
            (260, 131, 339), (280, 138, 395), (300, 144, 456), (340, 150, 590), (380, 151, 744), (420, 149, 921),
            (460, 144, 1130), (500, 139, 1376), (520, 138, 1518)
        ]),
        descent: FlightTrack([
            (150, 59.4, 85), (160, 68.7, 105), (180, 84.8, 144), (200, 97.3, 184), (220, 106, 223), (240, 112, 262),
            (260, 114, 301), (280, 112, 341), (300, 107, 380), (320, 98.8, 419), (340, 86.8, 459), (360, 71.3, 499),
            (380, 53.3, 535), (400, 38.6, 562), (420, 22.4, 587), (440, 11, 601), (460, 6.4, 607), (480, 2.4, 609), (500, 0, 609)
        ]),
        separation: 150,
        returnBurns: [361...384, 478...500])

    /// Falcon 9 to low orbit with a landing back at the launch site: Cygnus NG-25, November 2026.
    static let siteLanding = FlightProfile(
        climb: FlightTrack([
            (0, 0, 0), (20, 0.5, 0.1), (40, 2.8, 1.5), (60, 7.3, 4), (80, 14.6, 8), (100, 25.5, 16), (120, 40.7, 30),
            (140, 61.4, 52), (160, 83.7, 76), (180, 104, 103), (200, 122, 132), (220, 140, 163), (240, 157, 197),
            (260, 173, 234), (280, 187, 274), (300, 201, 319), (340, 223, 421), (380, 238, 545), (420, 248, 695),
            (460, 251, 881), (500, 252, 1110), (516, 252, 1220)
        ]),
        // The measured track drifts by a few kilometers. Here it ends at the pad.
        descent: FlightTrack([
            (137, 58, 48), (160, 82.8, 76), (180, 100, 90), (200, 111, 91), (220, 117, 84), (240, 118, 74), (260, 116, 64),
            (280, 110, 54), (300, 100, 44), (320, 86.9, 34), (340, 69.5, 24), (360, 48.4, 14), (380, 31.5, 7), (400, 16.4, 3),
            (420, 6.9, 1), (440, 1.9, 0.2), (458, 0, 0)
        ]),
        separation: 137,
        returnBurns: [150...201, 350...367, 432...458])

    /// Falcon 9 to a high orbit with a landing at sea: SES-11 and Thaicom 8.
    static let highOrbit = FlightProfile(
        climb: FlightTrack([
            (0, 0, 0), (20, 0.6, 0.1), (40, 2.9, 0.5), (60, 7.4, 1.5), (80, 14, 5), (100, 22.9, 14), (120, 34.5, 29),
            (140, 49.4, 54), (160, 66.5, 91), (180, 83.4, 135), (200, 98.9, 180), (220, 112.4, 228), (240, 124.1, 279),
            (260, 134.2, 333), (280, 142.8, 392), (300, 150, 454), (340, 160.7, 590), (380, 166.4, 745), (420, 168.2, 921),
            (460, 167.5, 1123), (500, 165.7, 1358), (540, 164.2, 1637)
        ]),
        descent: FlightTrack([
            (157, 65, 86), (180, 84.7, 133), (200, 98.4, 174), (220, 108.5, 215), (240, 115.3, 256), (260, 118.7, 297),
            (280, 118.6, 339), (300, 115.1, 380), (320, 108.2, 421), (340, 97.9, 462), (360, 84.2, 503), (380, 67, 545),
            (400, 47.1, 585), (420, 30.4, 615), (440, 15, 632), (460, 7, 639), (480, 2.5, 641), (505, 0, 641)
        ]),
        separation: 157,
        returnBurns: [390...415, 482...505])

    /// Falcon Heavy, whose side boosters fly like a Falcon 9 booster that returns: the first flight, 2018.
    static let heavy = FlightProfile(
        climb: FlightTrack([
            (0, 0, 0), (20, 0.9, 0.1), (40, 4.1, 1), (60, 9, 3), (80, 15.7, 6), (100, 24.9, 15), (120, 36.8, 29), (140, 51, 53),
            (160, 66.4, 87), (180, 82.1, 129), (200, 97.5, 179), (220, 110.6, 232), (240, 121.9, 288), (260, 131.6, 347),
            (280, 139.8, 410), (300, 146.5, 477), (340, 156.3, 623), (380, 163.3, 790), (420, 170, 979), (460, 176.1, 1198),
            (500, 179, 1455)
        ]),
        // The way back was not measured. It is that of a Falcon 9, moved to join the climb.
        descent: FlightTrack([
            (147, 56.3, 63), (170, 82.8, 88), (190, 100, 100), (210, 111, 100), (230, 117, 92), (250, 118, 81),
            (270, 116, 70), (290, 110, 59), (310, 100, 48), (330, 86.9, 37), (350, 69.5, 26), (370, 48.4, 15),
            (390, 31.5, 7), (410, 16.4, 3), (430, 6.9, 1), (450, 1.9, 0.2), (468, 0, 0)
        ]),
        separation: 147,
        returnBurns: [163...228, 379...389, 443...468])

    /// Starship with a booster that flies back to the tower: Flight 15, 2026.
    static let starship = FlightProfile(
        climb: FlightTrack([
            (0, 0, 0), (20, 0.6, 0.1), (40, 3.2, 2), (60, 8.3, 5), (80, 16, 11), (100, 26.5, 23), (120, 40.5, 41), (140, 57.3, 66),
            (160, 74.2, 94), (180, 89.7, 125), (200, 103.8, 159), (220, 116.5, 196), (240, 127.7, 236), (260, 137.3, 281),
            (280, 145.4, 329), (300, 151.8, 383), (340, 159.3, 507), (380, 159.7, 657), (420, 153, 840), (460, 155, 1063),
            (500, 164, 1337)
        ]),
        // The booster of this flight came down off the coast. The end is moved to the tower.
        descent: FlightTrack([
            (141, 58, 67), (160, 74, 89), (180, 84.5, 94), (200, 90, 86), (220, 92.3, 76), (240, 90.7, 65), (260, 85.3, 54),
            (280, 76.4, 43), (300, 63, 31), (320, 46.1, 19), (340, 25.7, 8), (360, 9, 2), (380, 0.7, 0.1), (395, 0, 0)
        ]),
        separation: 141,
        returnBurns: [146...182, 370...395])
}
