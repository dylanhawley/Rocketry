//
//  StarsView.swift
//  Rocketry
//
//  Created by Dylan Hawley on 10/27/24.
//

import SwiftUI

struct StarsView: View {
    /// Shifts the stars, so that launches do not all have the same sky.
    var seed = 0.0
    /// Draws half as many frames, which is enough in a list row.
    var isCompact = false

    @State private var meteorShower = MeteorShower()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let start = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: isCompact ? 1.0 / 30 : 1.0 / 60, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                if !reduceMotion {
                    meteorShower.update(date: timeline.date, size: size)
                    drawMeteors(in: context)
                }
                drawStars(in: context, size: size, time: timeline.date.timeIntervalSince(Self.start))
            }
        }
        .ignoresSafeArea()
        .mask(
            LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom)
        )
    }

    private func drawMeteors(in context: GraphicsContext) {
        let rightColors = [.clear, Color(red: 0.8, green: 1, blue: 1), .white]
        let leftColors = Array(rightColors.reversed())

        for meteor in meteorShower.meteors {
            var contextCopy = context

            if meteor.isMovingRight {
                contextCopy.rotate(by: .degrees(10))
                let path = Path(CGRect(x: meteor.x - meteor.length, y: meteor.y, width: meteor.length, height: 2))
                contextCopy.fill(path, with: .linearGradient(.init(colors: rightColors), startPoint: CGPoint(x: meteor.x - meteor.length, y: 0), endPoint: CGPoint(x: meteor.x, y: 0)))
            } else {
                contextCopy.rotate(by: .degrees(-10))
                let path = Path(CGRect(x: meteor.x, y: meteor.y, width: meteor.length, height: 2))
                contextCopy.fill(path, with: .linearGradient(.init(colors: leftColors), startPoint: CGPoint(x: meteor.x, y: 0), endPoint: CGPoint(x: meteor.x + meteor.length, y: 0)))
            }

            let glow = Path(ellipseIn: CGRect(x: meteor.x - 1, y: meteor.y - 1, width: 4, height: 4))
            contextCopy.addFilter(.blur(radius: 1))
            contextCopy.fill(glow, with: .color(white: 1))
        }
    }

    private func drawStars(in context: GraphicsContext, size: CGSize, time: Double) {
        // The stars are laid out for a phone; spread them over wider screens.
        let spread = max(1, size.width / 450)
        let shift = seed * 55 - time * 2

        // A filter blurs every shape drawn after it on its own, which is slow for this many stars.
        // Drawing them into a layer blurs them all at once.
        var blooms = context
        blooms.addFilter(.blur(radius: 3))
        var stars = context
        stars.addFilter(.blur(radius: 0.3))

        var visible: [(path: Path, star: Star, phase: Double, index: Int)] = []
        for (index, star) in Star.all.enumerated() where star.y < size.height {
            var x = (star.x + shift).truncatingRemainder(dividingBy: Star.fieldWidth)
            if x < 0 { x += Star.fieldWidth }
            // Starting left of the edge hides the jump back to the other side.
            x = (x - 50) * spread
            guard x > -10, x < size.width + 10 else { continue }
            let path = Path(ellipseIn: CGRect(x: x, y: star.y, width: star.size, height: star.size))
            visible.append((path, star, Double(index) + seed, index))
        }

        blooms.drawLayer { layer in
            for (path, star, phase, _) in visible where star.bloomInterval > 0 {
                let level = sin(phase + time) * star.bloomInterval - star.bloomInterval + 1
                guard level > 0 else { continue }
                layer.opacity = level
                for _ in 0..<3 { layer.fill(path, with: .color(white: 1)) }
            }
        }

        stars.drawLayer { layer in
            for (path, star, phase, index) in visible {
                layer.opacity = star.bloomInterval > 0 ? 1 : 0.5 + abs(sin(phase + time * 4)) / 1.5
                layer.fill(path, with: index.isMultiple(of: 5) ? .color(red: 1, green: 0.85, blue: 0.8) : .color(white: 1))
            }
        }
    }
}

#Preview {
    StarsView()
        .background(.black)
}
