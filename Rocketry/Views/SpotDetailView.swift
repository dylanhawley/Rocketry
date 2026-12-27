//
//  SpotDetailView.swift
//  Rocketry
//

import MapKit
import SwiftUI

/// A viewing spot, with a picture of how the launch would look from there.
struct SpotDetailView: View {
    let launch: Launch
    let spot: ViewingSpot
    @State private var showsMoment = false
    /// The moment that is pictured, in seconds after liftoff.
    @State private var time: TimeInterval = 60
    @State private var facts: FlightFacts?
    @ScaledMetric private var factWidth = 80.0

    /// What can be told from the path in the sky.
    private struct FlightFacts: Sendable {
        /// In millimeters.
        let lens: Int
        /// In degrees above the horizon.
        let highest: Int
        /// In seconds after liftoff.
        let firstSeen: TimeInterval
    }

    var body: some View {
        let input = SpotSceneInput(launch: launch, details: LaunchDetails.shared[launch], spot: spot)
        ScrollView {
            VStack(spacing: 16) {
                picture(input)
                VStack(alignment: .leading, spacing: 16) {
                    header
                    factsCard(input)
                    aboutCard
                    visitCard
                    directionsButton
                    notes(input)
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .background { SkyView(launch: launch).ignoresSafeArea() }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: input.key) { facts = await Self.facts(for: input) }
    }

    // MARK: - Picture

    private func picture(_ input: SpotSceneInput) -> some View {
        VStack(spacing: 12) {
            SpotSceneView(
                launch: launch, details: LaunchDetails.shared[launch], spot: spot,
                style: showsMoment && input.path != nil ? .moment(time) : .longExposure)
                .frame(maxWidth: .infinity)
                .containerRelativeFrame(.vertical) { height, _ in height * 0.62 }
            // Below the picture, since the pad is near its bottom. Without a path there is nothing that moves.
            if input.path != nil {
                controls(isDay: input.isDay)
            }
        }
    }

    private func controls(isDay: Bool) -> some View {
        VStack(spacing: 10) {
            if showsMoment {
                HStack(spacing: 12) {
                    Text(MissionClock.text(forOffset: time))
                        .font(.subheadline.monospacedDigit())
                        .accessibilityHidden(true)
                    Slider(value: $time, in: 0...300, label: { Text("Time after liftoff") })
                        .accessibilityValue(MissionClock.text(forOffset: time))
                }
            }
            Picker("Kind of picture", selection: $showsMoment) {
                Text(isDay ? "Exhaust trail" : "Long exposure").tag(false)
                Text("Moment").tag(true)
            }
            .pickerStyle(.segmented)
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .frame(maxWidth: 420)
        .padding(.horizontal)
    }

    // MARK: - Text

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(spot.name)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Illustration of \(launch.mission.removingParenthesizedText()), not a photo")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.75))
        }
    }

    private func factsCard(_ input: SpotSceneInput) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: factWidth), alignment: .topLeading)], alignment: .leading, spacing: 12) {
            fact("Look", SpotSceneInput.compassName(input.padBearing).capitalized)
            fact(ViewingSpot.padName(at: input.pad) ?? "Pad", spot.distanceText(to: launch))
            if let facts {
                fact("Highest", "\(facts.highest)°")
                fact("Lens", "\(facts.lens) mm")
                if facts.firstSeen > 10 {
                    fact("First seen", MissionClock.text(forOffset: facts.firstSeen))
                }
            }
        }
        .padding()
        .infoCard()
    }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
            Text(value)
                .font(.headline)
        }
        .accessibilityElement(children: .combine)
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(spot.summary)
            if let photoTip = spot.photoTip {
                Label(photoTip, systemImage: "camera.fill")
                    .foregroundStyle(.white.opacity(0.75))
            }
            if spot.isClosed(for: launch) {
                Label("Closes at dusk, and this launch is in the dark.", systemImage: "moon.fill")
                    .foregroundStyle(.orange)
            }
            if let caution = spot.caution {
                Label(caution, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .infoCard()
    }

    private var visitCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Fee", value: spot.fee ?? "Free")
            if let hours = spot.hours {
                Divider()
                LabeledContent("Hours", value: hours)
            }
            Divider()
            Text("Checked \(ViewingSpot.lastChecked). Rules can change on launch day.")
                .foregroundStyle(.white.opacity(0.75))
            if let link = spot.link {
                Link("Official page", destination: link)
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .infoCard()
    }

    private var directionsButton: some View {
        Button {
            let item = MKMapItem(location: CLLocation(latitude: spot.latitude, longitude: spot.longitude), address: nil)
            item.name = spot.name
            item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
        } label: {
            Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityHint("Opens Maps")
    }

    /// What the picture can't know.
    private func notes(_ input: SpotSceneInput) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let path = input.path {
                if input.hasOtherPath {
                    Text("This launch could also fly another way. The picture shows it flying \(SpotSceneInput.compassName(path.heading)).")
                }
                Text(path.profile.isBorrowed
                     ? "The path is an estimate from flights of another rocket. The real one can differ by several degrees."
                     : "The path is an estimate from earlier flights. The real one can differ by a few degrees.")
            } else {
                Text("The direction of this launch is not known, so the picture only shows the glow at the pad.")
            }
            if input.date == nil {
                Text("The time is not set yet, so the picture shows a launch at night.")
            }
        }
        .font(.footnote)
        .foregroundStyle(.white.opacity(0.75))
    }

    /// Works out the facts away from the main actor. There are none if the rocket stays out of sight.
    private static func facts(for input: SpotSceneInput) async -> FlightFacts? {
        guard input.path != nil else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> FlightFacts? in
            // The shape of a photo from a camera held upright.
            let painter = SpotScenePainter(input: input, size: CGSize(width: 240, height: 360))
            guard let highest = painter.climb.highest, let first = painter.climb.firstVisible else { return nil }
            return FlightFacts(
                lens: Int(painter.lens.rounded()), highest: Int(highest.elevation.rounded()), firstSeen: first.time)
        }.value
    }
}

#if DEBUG
#Preview {
    ModelContainerPreview(PreviewSampleData.inMemoryContainer) {
        NavigationStack {
            SpotDetailView(launch: Launch.sampleLaunches[0], spot: ViewingSpot.all[0])
        }
        .preferredColorScheme(.dark)
    }
}
#endif
