//
//  Star.swift
//  Rocketry
//
//  Created by Dylan Hawley on 10/27/24.
//

import Foundation

struct Star {
    /// The area that the stars are spread over. They drift across it and start again.
    static let fieldWidth = 550.0
    static let fieldHeight = 600.0

    /// Laid out once and shared by every night sky.
    static let all: [Star] = (0..<200).map { _ in
        Star(
            x: .random(in: 0..<fieldWidth),
            y: .random(in: 0..<fieldHeight),
            size: .random(in: 1...3)
        )
    }

    let x: Double
    let y: Double
    let size: Double
    /// How rarely the star blooms, or 0 if it only flickers.
    let bloomInterval: Double

    private init(x: Double, y: Double, size: Double) {
        self.x = x
        self.y = y
        self.size = size
        bloomInterval = size > 2 ? .random(in: 3...20) : 0
    }
}
