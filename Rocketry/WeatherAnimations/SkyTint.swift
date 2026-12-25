//
//  SkyTint.swift
//  Rocketry
//

import SwiftUI

extension Text {
    /// Brightens the sky behind the text instead of covering it, like the secondary text in Apple Weather.
    /// It turns pale blue on a blue sky and gray on a dark one.
    func skyTinted() -> some View {
        foregroundStyle(Color(red: 235 / 255, green: 235 / 255, blue: 245 / 255).opacity(0.6))
            .blendMode(.plusLighter)
            // A shadow would be brightened away with the text, so this blurred copy darkens the sky instead.
            .background { foregroundStyle(.black.opacity(0.5)).blur(radius: 2).accessibilityHidden(true) }
    }
}
