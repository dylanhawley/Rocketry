//
//  PreviewSampleData.swift
//  Rocketry
//
//  Created by Dylan Hawley on 8/27/24.
//

import SwiftData
import SwiftUI

/// An actor that provides an in-memory model container for previews.
actor PreviewSampleData {
    @MainActor
    static var container: ModelContainer = {
        return try! inMemoryContainer()
    }()

    @MainActor
    static var inMemoryContainer: () throws -> ModelContainer = {
        let schema = Schema([Launch.self])
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: schema, configurations: [configuration])
        let sampleData: [any PersistentModel] = Launch.sampleLaunches
        Task { @MainActor in
            sampleData.forEach {
                container.mainContext.insert($0)
            }
        }
        return container
    }
}

// Sample launches for use in previews
extension Launch {
    @MainActor static let sampleLaunches: [Launch] = [
        .sample(
            code: "1", hoursFromNow: 26, precision: "MIN", provider: "SpaceX",
            vehicle: "Falcon 9 Block 5", mission: "Starlink Group 8-9",
            details: "A batch of satellites for the Starlink mega-constellation - SpaceX's project for space-based Internet communication system.",
            orbit: "LEO", pad: "Space Launch Complex 40", locality: "Cape Canaveral SFS, FL, USA",
            longitude: -80.57735736, latitude: 28.56194122, timezone_name: "America/New_York"
        ),
        .sample(
            code: "2", hoursFromNow: 24 * 6, precision: "DAY", provider: "SpaceX",
            vehicle: "Falcon 9 Block 5", mission: "WorldView Legion 3 & 4",
            details: "WorldView Legion is a constellation of Earth observation satellites built and operated by Maxar.",
            orbit: "SSO", pad: "Space Launch Complex 4E", locality: "Vandenberg SFB, CA, USA",
            longitude: -120.611, latitude: 34.632, timezone_name: "America/Los_Angeles"
        ),
        .sample(
            code: "3", hoursFromNow: 24 * 40, precision: "M", provider: "United Launch Alliance",
            vehicle: "Atlas V 551", mission: "USSF-51",
            details: "Classified payload for the US Space Force.",
            orbit: "GTO", pad: "Space Launch Complex 41", locality: "Cape Canaveral SFS, FL, USA",
            longitude: -80.58303644, latitude: 28.58341025, timezone_name: "America/New_York"
        )
    ]

    private static func sample(
        code: String, hoursFromNow: Double, precision: String, provider: String,
        vehicle: String, mission: String, details: String,
        orbit: String, pad: String, locality: String,
        longitude: Double, latitude: Double, timezone_name: String
    ) -> Launch {
        let net = Date(timeIntervalSinceNow: hoursFromNow * 60 * 60)
        return Launch(
            code: code, url: "", status: "Go", last_updated: .now,
            net: net, window_start: net, window_end: net, net_precision: precision,
            launch_service_provider: provider, vehicle: vehicle, mission: mission, details: details,
            orbit: orbit, pad: pad, pad_locality: locality, pad_details: "", country_code: "USA",
            longitude: longitude, latitude: latitude, timezone_name: timezone_name
        )
    }
}
