//
//  SkyOrientation.swift
//  Rocketry
//

import Foundation
import simd

/// Works out which way the phone faces, from the camera's tracking and the compass.
///
/// The compass knows north but wavers by several degrees. The camera's tracking follows turns smoothly but
/// doesn't know north. So this measures the difference between the two over many seconds, and otherwise trusts
/// the camera.
///
/// In the dark, or in front of a plain wall, the camera has nothing to follow and stops noticing turns. The
/// difference then changes with every turn, and north with it. So there the compass, which the phone steadies with
/// its gyroscope, is used alone.
struct SkyOrientation {
    /// What the phone's motion sensors say.
    struct Compass {
        /// Turns directions in the world into directions seen from the upright phone. See `SkyCamera` for the axes.
        var view: simd_double3x3
        /// How fast the phone turns to the right, in radians per second. This comes from the gyroscope alone.
        var turnRate: Double
        /// How much to trust the direction of north, from 0 to 1.
        var trust: Double
    }

    /// How long it takes to go over to the compass's own north when the camera loses track, in seconds.
    private static let settling = 3.0
    /// How long a difference between the camera's turns and the gyroscope's is remembered, in seconds. It is long
    /// enough to notice slow turns, and short enough to forget the gyroscope's own drift.
    private static let strayMemory = 10.0
    /// How far apart the two can be before the camera isn't believed. Fast turns alone give a few degrees,
    /// because the two don't measure at quite the same moment.
    private static let strayLimit = 12 * Double.pi / 180

    /// Whether the camera has nothing to follow, so that only the compass is used.
    private(set) var usesCompassAlone = false

    private var north = NorthEstimate()
    /// The seconds of trusted compass measurements so far.
    private var heard = 0.0
    /// The angle from the compass's north to the one shown.
    private var correction = 0.0
    private var lastView: simd_double3x3?
    /// How much more the camera turned than the gyroscope lately.
    private var strayed = 0.0
    /// The camera's chance to show that it follows turns again, once it isn't believed.
    private var trial: Trial?

    /// Takes in one camera frame.
    /// - Parameters:
    ///   - view: Turns directions in the camera's own world, which has an unknown north, into directions seen from the phone.
    ///   - isTracking: Whether the camera says that it can follow turns.
    ///   - compass: The motion sensors at the same time, if they are running.
    ///   - elapsed: The seconds since the last frame.
    ///   - keepsNorth: Whether the user lined up north by hand, so that the compass must not change it.
    /// - Returns: Turns directions in the world into directions seen from the phone. It is `nil` until north is known.
    mutating func update(
        view: simd_double3x3, isTracking: Bool, compass: Compass?, elapsed: TimeInterval, keepsNorth: Bool
    ) -> simd_double3x3? {
        compare(view: view, isTracking: isTracking, with: compass, elapsed: elapsed)
        if let compass { heard += compass.trust * elapsed }

        guard isTracking, trial == nil else {
            usesCompassAlone = true
            north.fade(elapsed)
            guard let compass, heard >= NorthEstimate.enough else { return nil }
            if !keepsNorth { correction *= exp(-elapsed / Self.settling) }
            return compass.view * Self.turn(correction)
        }

        if usesCompassAlone {
            // The camera may count its turns from a new direction now. It goes on from what was shown.
            guard let compass, heard >= NorthEstimate.enough else { return nil }
            let shown = compass.view * Self.turn(correction)
            north = NorthEstimate(angle: Self.angle(view.transpose * shown), weight: max(north.weight, NorthEstimate.enough))
            usesCompassAlone = false
        }
        if let compass, !keepsNorth {
            north.add(Self.angle(view.transpose * compass.view), weight: compass.trust * elapsed)
        }
        guard let offset = north.angle else { return nil }
        let shown = view * Self.turn(offset)
        if let compass { correction = Self.angle(compass.view.transpose * shown) }
        return shown
    }

    /// Notices when the camera misses turns that the gyroscope feels, or sees turns that didn't happen. It can say
    /// that it is tracking all the same.
    private mutating func compare(
        view: simd_double3x3, isTracking: Bool, with compass: Compass?, elapsed: TimeInterval
    ) {
        guard isTracking else {
            // The camera may count its turns from a new direction when it is back.
            lastView = nil
            strayed = 0
            if trial != nil { trial = Trial() }
            return
        }
        defer { lastView = view }
        // After a pause it's not known how far the phone turned.
        guard let lastView, let compass, elapsed > 0, elapsed < 0.25 else { return }
        let felt = compass.turnRate * elapsed
        let difference = Self.angle(lastView.transpose * view) - felt
        if trial != nil {
            trial?.add(felt: felt, difference: difference)
            if trial?.isPassed == true { (trial, strayed) = (nil, 0) }
            return
        }
        let before = strayed * exp(-elapsed / Self.strayMemory)
        if abs(before + difference) > Self.strayLimit {
            // What was shown last went along with the camera's mistake.
            correction -= before
            trial = Trial()
        } else {
            strayed = before + difference
        }
    }

    /// Follows the phone until it has turned a good way with the camera and the gyroscope agreeing. At rest they
    /// always agree, so that says nothing.
    private struct Trial {
        private static let turnNeeded = 20 * Double.pi / 180
        private static let differenceAllowed = 6 * Double.pi / 180

        private var turned = 0.0
        private var farthest = (left: 0.0, right: 0.0)
        private var difference = 0.0

        var isPassed: Bool { farthest.right - farthest.left > Self.turnNeeded }

        mutating func add(felt: Double, difference new: Double) {
            turned += felt
            farthest = (min(farthest.left, turned), max(farthest.right, turned))
            difference += new
            if abs(difference) > Self.differenceAllowed { self = Trial() }
        }
    }

    /// Lowers all bearings by an angle in radians.
    static func turn(_ angle: Double) -> simd_double3x3 {
        simd_double3x3(rows: [
            SIMD3<Double>(cos(angle), 0, sin(angle)),
            SIMD3<Double>(0, 1, 0),
            SIMD3<Double>(-sin(angle), 0, cos(angle))
        ])
    }

    /// The angle that comes closest to giving this rotation with `turn`.
    private static func angle(_ rotation: simd_double3x3) -> Double {
        atan2(rotation.columns.2.x - rotation.columns.0.z, rotation.columns.0.x + rotation.columns.2.z)
    }
}

/// A running average of the angle between the camera's and the true bearing, which forgets what is long past.
private struct NorthEstimate {
    /// How many seconds of good measurements count.
    private static let memory = 15.0
    /// How quickly measurements lose their value while the camera isn't tracking, in seconds.
    private static let fading = 5.0
    /// How many are needed for a first answer.
    static let enough = 0.15

    /// Angles can't be averaged as numbers, since 359 and 1 degrees are close. Arrows can.
    private var sum = SIMD2<Double>(0, 0)
    private(set) var weight = 0.0

    init() {}

    init(angle: Double, weight: Double) {
        sum = SIMD2<Double>(cos(angle), sin(angle)) * weight
        self.weight = weight
    }

    /// In radians, or `nil` if there is not enough to go by yet.
    var angle: Double? {
        weight >= Self.enough ? atan2(sum.y, sum.x) : nil
    }

    mutating func add(_ angle: Double, weight new: Double) {
        // Poor measurements also make it forget less, so that they don't replace good ones.
        let kept = exp(-new / Self.memory)
        sum = sum * kept + SIMD2<Double>(cos(angle), sin(angle)) * new
        weight = weight * kept + new
    }

    mutating func fade(_ elapsed: TimeInterval) {
        let kept = exp(-elapsed / Self.fading)
        sum *= kept
        weight *= kept
    }
}
