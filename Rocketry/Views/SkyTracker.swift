//
//  SkyTracker.swift
//  Rocketry
//

import ARKit
import AVFoundation
import CoreLocation
import CoreMotion
import SwiftUI

/// Follows where the phone's camera points in the sky.
///
/// ARKit follows turns, and Core Motion has the compass. `SkyOrientation` puts the two together. ARKit can line
/// itself up with north too, but then the picture jumps whenever the compass changes its mind.
///
/// The user's place is only held in memory while the screen is open.
@MainActor
@Observable
final class SkyTracker: NSObject {
    enum Problem {
        case cameraDenied, locationDenied, notSupported
    }

    /// What the camera sees, or `nil` until north is found.
    private(set) var camera: SkyCamera?
    /// Where the user is, once known.
    private(set) var location: CLLocationCoordinate2D?
    private(set) var hasPreciseLocation = false
    /// Whether the compass has been unsure for a while. Moving the phone in a figure eight helps it.
    private(set) var needsCalibration = false
    /// Whether the camera has had nothing to follow for a while, as in the dark, so that only the compass is used.
    private(set) var usesCompassAlone = false
    private(set) var problem: Problem?
    /// How far the user moved everything to the right by hand, in degrees. The compass is ignored from then on.
    var manualTurn = 0.0 {
        didSet { updateSimulatedCamera() }
    }
    /// The size of the camera picture on screen.
    @ObservationIgnored var viewSize = CGSize.zero {
        didSet { updateSimulatedCamera() }
    }

    @ObservationIgnored let session = ARSession()
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private let locationManager = CLLocationManager()
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var askedForPreciseLocation = false
    @ObservationIgnored private var orientation = SkyOrientation()
    @ObservationIgnored private var lastFrame: TimeInterval?
    @ObservationIgnored private var lastGoodCompass: TimeInterval?
    @ObservationIgnored private var lastTracking: TimeInterval?
    /// Where the pretend camera of the Simulator points.
    @ObservationIgnored private var simulatedBearing = 0.0
    @ObservationIgnored private var simulatedPitch = 12.0

    override init() {
        super.init()
    }

    /// Whether there is a real camera picture to show.
    static var hasCamera: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }

    /// - Parameter pad: Where the launch pad is. The Simulator starts facing away from it.
    func start(pad: CLLocationCoordinate2D) {
        guard !isRunning else { return }
        isRunning = true
        #if targetEnvironment(simulator)
        let place = CLLocationCoordinate2D(latitude: 28.6145, longitude: -80.8048)
        location = place
        hasPreciseLocation = true
        simulatedBearing = SkyPoint(time: 0, altitude: 0, above: pad, from: place).bearing + 127
        updateSimulatedCamera()
        #else
        problem = nil
        Task { await startTracking() }
        #endif
    }

    func stop() {
        isRunning = false
        session.pause()
        motion.stopDeviceMotionUpdates()
        locationManager.stopUpdatingLocation()
        lastFrame = nil
    }

    /// Turns the pretend camera of the Simulator.
    func look(right: Double, up: Double) {
        simulatedBearing += right
        simulatedPitch = min(max(simulatedPitch + up, -85), 85)
        updateSimulatedCamera()
    }

    private func updateSimulatedCamera() {
        guard !Self.hasCamera, isRunning, viewSize.height > 0 else { return }
        camera = SkyCamera(bearing: simulatedBearing - manualTurn, pitch: simulatedPitch, verticalAngle: 66, size: viewSize)
    }

    // MARK: Tracking

    private func startTracking() async {
        guard ARWorldTrackingConfiguration.isSupported, Self.referenceFrame != nil else {
            problem = .notSupported
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            problem = .cameraDenied
            return
        }
        // The screen can be closed while iOS asks.
        guard isRunning else { return }

        session.delegate = self
        session.delegateQueue = .main
        runSession()

        locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        locationManager.distanceFilter = 25
        locationManager.delegate = self
        updateLocationAccess()
    }

    private func runSession() {
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.isLightEstimationEnabled = false
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        // ARKit counts turns from a new direction now.
        orientation = SkyOrientation()
        manualTurn = 0
        lastFrame = nil
        lastTracking = nil
        usesCompassAlone = false
        camera = nil
    }

    private static var referenceFrame: CMAttitudeReferenceFrame? {
        let available = CMMotionManager.availableAttitudeReferenceFrames()
        if available.contains(.xTrueNorthZVertical) { return .xTrueNorthZVertical }
        return available.contains(.xMagneticNorthZVertical) ? .xMagneticNorthZVertical : nil
    }

    private func updateLocationAccess() {
        guard isRunning else { return }
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            problem = .locationDenied
        default:
            if problem == .locationDenied { problem = nil }
            hasPreciseLocation = locationManager.accuracyAuthorization == .fullAccuracy
            if !hasPreciseLocation, !askedForPreciseLocation {
                askedForPreciseLocation = true
                // An answer changes the authorization, which is reported to the delegate.
                locationManager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "LaunchPath") { @Sendable _ in }
            }
            locationManager.startUpdatingLocation()
        }
    }

    private func moved(to coordinate: CLLocationCoordinate2D) {
        guard isRunning else { return }
        location = coordinate
        // True north depends on the place, so there is no use in starting this before.
        if !motion.isDeviceMotionActive, let frame = Self.referenceFrame {
            motion.deviceMotionUpdateInterval = 1.0 / 60
            motion.startDeviceMotionUpdates(using: frame)
        }
    }

    private func failed(cameraDenied: Bool) {
        problem = cameraDenied ? .cameraDenied : .notSupported
        camera = nil
    }

    /// - Parameters:
    ///   - view: Turns directions in ARKit's world into directions seen from the upright phone.
    ///   - isTracking: Whether ARKit can follow turns.
    ///   - focalLength: In pixels of the camera's picture.
    ///   - imageSize: The size of the camera's picture, which lies on its side.
    private func update(
        time: TimeInterval, view: simd_double3x3, isTracking: Bool, focalLength: Double, imageSize: CGSize
    ) {
        guard isRunning, viewSize.width > 0, viewSize.height > 0 else { return }
        let elapsed = max(time - (lastFrame ?? time), 0)
        lastFrame = time

        let rotation = orientation.update(
            view: view, isTracking: isTracking, compass: compass(at: time), elapsed: elapsed, keepsNorth: manualTurn != 0)
        updateCompassAlone(time: time)
        guard let rotation else { return }
        // The picture fills the screen, so that its sides or its top and bottom are cut off.
        let scale = max(viewSize.width / imageSize.height, viewSize.height / imageSize.width)
        camera = SkyCamera(
            rotation: rotation * SkyOrientation.turn(-manualTurn * .pi / 180), size: viewSize, focalLength: focalLength * scale)
    }

    /// What Core Motion measured last, if that was about at a camera frame's time.
    private func compass(at time: TimeInterval) -> SkyOrientation.Compass? {
        guard let motion = self.motion.deviceMotion else { return nil }
        updateCalibration(motion.magneticField.accuracy, time: time)
        guard abs(time - motion.timestamp) < 0.2 else { return nil }

        // The axes point north, west and up.
        let q = motion.attitude.quaternion
        let turn = simd_quatd(ix: q.x, iy: q.y, iz: q.z, r: q.w)
        let down = SIMD3<Double>(motion.gravity.x, motion.gravity.y, motion.gravity.z)
        // Core Motion doesn't say in which direction its turn goes. The right one takes up to up.
        let toPhone = turn.act(-down).z > 0.95 ? turn.inverse : turn
        let (north, west, up) = (SIMD3<Double>(1, 0, 0), SIMD3<Double>(0, 1, 0), SIMD3<Double>(0, 0, 1))

        let rate = SIMD3<Double>(motion.rotationRate.x, motion.rotationRate.y, motion.rotationRate.z)
        let trust: Double = switch motion.magneticField.accuracy {
        case .high: 1
        case .medium: 0.6
        case .low: 0.15
        default: 0.05
        }
        return SkyOrientation.Compass(
            view: simd_double3x3(columns: (toPhone.act(-west), toPhone.act(up), toPhone.act(-north))),
            // Seen from above, a turn to the right goes against the direction that Core Motion counts in.
            turnRate: simd_dot(rate, down),
            // During fast turns the two measurements are not from quite the same moment.
            trust: trust * (simd_length(rate) > 1.5 ? 0.1 : 1))
    }

    private func updateCompassAlone(time: TimeInterval) {
        if !orientation.usesCompassAlone || lastTracking == nil { lastTracking = time }
        // ARKit always needs a moment to start, and fast turns can throw it off briefly.
        let isAlone = time - (lastTracking ?? time) > 3
        // Setting it on each frame would redraw the views that show it.
        if isAlone != usesCompassAlone { usesCompassAlone = isAlone }
    }

    private func updateCalibration(_ accuracy: CMMagneticFieldCalibrationAccuracy, time: TimeInterval) {
        if accuracy == .medium || accuracy == .high || lastGoodCompass == nil { lastGoodCompass = time }
        let isPoor = time - (lastGoodCompass ?? time) > 3
        // Setting it on each frame would redraw the views that show it.
        if isPoor != needsCalibration { needsCalibration = isPoor }
    }
}

/// The session calls its delegate on the main queue, as it was told to.
extension SkyTracker: ARSessionDelegate {
    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        // Only numbers are passed on, because ARKit stops when frames are kept.
        let time = frame.timestamp
        let view = frame.camera.viewMatrix(for: .portrait)
        func axis(_ column: SIMD4<Float>) -> SIMD3<Double> {
            SIMD3<Double>(Double(column.x), Double(column.y), Double(column.z))
        }
        let rotation = simd_double3x3(columns: (axis(view.columns.0), axis(view.columns.1), axis(view.columns.2)))
        let focalLength = Double(frame.camera.intrinsics.columns.0.x)
        let imageSize = frame.camera.imageResolution
        let isTracking = if case .normal = frame.camera.trackingState { true } else { false }
        MainActor.assumeIsolated {
            update(time: time, view: rotation, isTracking: isTracking, focalLength: focalLength, imageSize: imageSize)
        }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        let isDenied = (error as? ARError)?.code == .cameraUnauthorized
        MainActor.assumeIsolated { failed(cameraDenied: isDenied) }
    }

    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        MainActor.assumeIsolated {
            if isRunning { runSession() }
        }
    }
}

/// Core Location calls its delegate on the thread that made the manager, which is the main thread.
extension SkyTracker: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { updateLocationAccess() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        MainActor.assumeIsolated { moved(to: coordinate) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Core Location keeps trying, and the screen says that it is still looking.
    }
}

/// The picture of the tracker's camera.
struct CameraBackground: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session = session
        view.scene = SCNScene()
        view.automaticallyUpdatesLighting = false
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {}
}
