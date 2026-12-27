//
//  AcknowledgementsView.swift
//  Rocketry
//
//  Created by Dylan Hawley on 12/31/24.
//

import SwiftUI
import WeatherKit

struct AcknowledgementsView: View {
    @State private var attribution: WeatherAttribution?

    var body: some View {
        Form {
            Section() {
                if let attribution {
                    HStack {
                        AsyncImage(url: attribution.combinedMarkDarkURL) { image in
                                image
                                    .resizable()
                                    .scaledToFit()
                                    .frame(height: 14)
                        } placeholder: {
                            ProgressView()
                        }
                        Spacer()
                        Link("Other Data Sources", destination: attribution.legalPageURL)
                    }
                }
                Link("Launch Library 2", destination: URL(string: "https://ll.thespacedevs.com/docs/")!)
                Link("The Space Devs", destination: URL(string: "https://thespacedevs.com/")!)
                Text("We gather space flight data from Launch Library 2, an open-source initiative maintained by The Space Devs")
            }
            Section {
                Link("flight-replay", destination: URL(string: "https://github.com/egnaro9/flight-replay")!)
                Link("SpaceX Telemetry Data", destination: URL(string: "https://github.com/shahar603/Telemetry-Data")!)
                Text("Launch paths are estimated from flights that these projects measured from webcasts")
            }
            Section {
                Text("Thank you for supporting Rocketry. We hope you enjoy using this app as much as we enjoyed building it!")
                .multilineTextAlignment(.leading)
            }
        }
        .navigationTitle("Acknowledgements")
        .task { attribution = try? await WeatherService.shared.attribution }
    }
}

#Preview {
    AcknowledgementsView()
}
