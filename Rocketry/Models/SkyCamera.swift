//
//  SkyCamera.swift
//  Rocketry
//

import simd
import SwiftUI

/// Works out where on screen a direction in the sky appears.
///
/// The world's axes point east, up and south, like those of ARKit when it is aligned with north.
struct SkyCamera: Equatable {
    /// Turns directions in the world into directions seen from the camera, which looks along its negative z axis.
    var rotation: simd_double3x3
    var size: CGSize
    /// The distance from the eye to the screen, in points.
    var focalLength: Double

    init(rotation: simd_double3x3, size: CGSize, focalLength: Double) {
        self.rotation = rotation
        self.size = size
        self.focalLength = focalLength
    }

    /// A camera held level.
    /// - Parameters:
    ///   - bearing: Degrees clockwise from north.
    ///   - pitch: Degrees above the horizon.
    ///   - verticalAngle: How much the picture shows from top to bottom, in degrees.
    init(bearing: Double, pitch: Double, verticalAngle: Double, size: CGSize) {
        let forward = Self.direction(bearing: bearing, elevation: pitch)
        let right = Self.direction(bearing: bearing + 90, elevation: 0)
        let up = simd_cross(right, forward)
        self.init(
            rotation: simd_double3x3(rows: [right, up, -forward]),
            size: size,
            focalLength: size.height / 2 / tan(verticalAngle * .pi / 360))
    }

    static func direction(bearing: Double, elevation: Double) -> SIMD3<Double> {
        let (bearing, elevation) = (bearing * .pi / 180, elevation * .pi / 180)
        return [cos(elevation) * sin(bearing), sin(elevation), -cos(elevation) * cos(bearing)]
    }

    /// The place on screen, which can be past its edges, or `nil` for something beside or behind the camera.
    func project(bearing: Double, elevation: Double) -> CGPoint? {
        let seen = rotation * Self.direction(bearing: bearing, elevation: elevation)
        guard seen.z < -0.05 else { return nil }
        return CGPoint(
            x: size.width / 2 + seen.x / -seen.z * focalLength,
            y: size.height / 2 - seen.y / -seen.z * focalLength)
    }

    func project(_ point: SkyPoint) -> CGPoint? {
        project(bearing: point.bearing, elevation: point.elevation)
    }

    /// Which way on screen something lies that can be anywhere around the camera, in radians.
    /// 0 is to the right and a quarter turn is down.
    func screenAngle(to point: SkyPoint) -> Double {
        let seen = rotation * Self.direction(bearing: point.bearing, elevation: point.elevation)
        return atan2(-seen.y, seen.x)
    }

    /// The direction that a place on screen shows, in degrees.
    func direction(at point: CGPoint) -> (bearing: Double, elevation: Double) {
        let seen = SIMD3((point.x - size.width / 2) / focalLength, (size.height / 2 - point.y) / focalLength, -1)
        let world = rotation.transpose * simd_normalize(seen)
        let bearing = atan2(world.x, -world.z) * 180 / .pi
        return (bearing < 0 ? bearing + 360 : bearing, asin(min(max(world.y, -1), 1)) * 180 / .pi)
    }

    /// Where the middle of the screen points.
    var bearing: Double { direction(at: CGPoint(x: size.width / 2, y: size.height / 2)).bearing }
    var pitch: Double { direction(at: CGPoint(x: size.width / 2, y: size.height / 2)).elevation }

    /// How far to turn to face a bearing, from -180 to 180. It is negative to the left.
    func turn(to target: Double) -> Double {
        Self.turn(from: bearing, to: target)
    }

    static func turn(from bearing: Double, to target: Double) -> Double {
        let difference = (target - bearing).truncatingRemainder(dividingBy: 360)
        if difference > 180 { return difference - 360 }
        return difference < -180 ? difference + 360 : difference
    }
}
