//
//  MissionDetailsView.swift
//  Rocketry
//
//  Created by Dylan Hawley on 12/2/24.
//

import SwiftUI

struct MissionDetailsView: View {
    let launch: Launch
    @State private var isExpanded: Bool = false
    private let viewingPreferences = ViewingPreferences()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if viewingPreferences.isGoodToWatch(launch.weather) {
                GoodToWatchView()
                Divider()
            }
            // Long vehicle and status names do not fit side by side on narrow screens.
            ViewThatFits(in: .horizontal) {
                HStack { tags }
                VStack(alignment: .leading) { tags }
            }
            Text(launch.details)
            .lineLimit(isExpanded ? nil : 3)
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isExpanded.toggle()
                }
            }
        }
        .font(Font.system(size: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private var tags: some View {
        if let status = launch.status {
            tag(status.abbrev, icon: status.icon, background: status.displayColor.opacity(0.1))
                .foregroundStyle(status.displayColor)
        }
        tag(launch.vehicle, icon: Image("rocket"))
        tag(launch.orbit, icon: Image(systemName: "globe.americas"))
    }

    private func tag(_ text: String, icon: Image, background: Color = Color(.tertiarySystemFill)) -> some View {
        Label {
            Text(text)
        } icon: {
            icon
        }
        .lineLimit(1)
        .padding(5)
        .background(background, in: RoundedRectangle(cornerRadius: 5))
        .labelStyle(CustomLabel(spacing: 4))
    }
}

private extension MissionStatus {
    /// Some icons are custom symbols from the asset catalog.
    var icon: Image {
        UIImage(systemName: iconName) != nil ? Image(systemName: iconName) : Image(iconName)
    }
}

//#Preview {
//    MissionDetailsView()
//}
