//
//  StillWeather.swift
//  Rocketry
//

import SwiftUI
import UIKit
import simd

/// One frame of the weather, drawn without the graphics processor.
///
/// iOS does not let a widget use the graphics processor while it updates in the background, so it cannot run
/// Weather.metal. This is the same drawing in Swift, for a list row's size. Keep the two alike, except that
/// the sun, fog, snow and lightning are dimmer here, since a widget's text covers most of it.
struct StillWeather {
    let solarDay: SolarDay
    let scene: WeatherScene
    var seed = 0.0

    /// Returns `nil` if there is nothing to draw over the sky.
    func image(size: CGSize, scale: CGFloat = 2) -> UIImage? {
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let hasStars = solarDay.isNight && scene.clearness > 0.05
        guard width > 0, height > 0, solarDay.isSunUp || hasStars || scene != .clear, let noise = Noise.shared else { return nil }

        let painter = Painter(self, size: SIMD2(Float(size.width), Float(size.height)), noise: noise)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let position = SIMD2(Float(x) + 0.5, Float(y) + 0.5) / Float(scale)
                let color = simd_clamp(painter.color(at: position), SIMD4(repeating: 0), SIMD4(repeating: 1))
                let index = (y * width + x) * 4
                // Colors are premultiplied, so none may be brighter than the opacity.
                let alpha = (color.w * 255).rounded()
                for channel in 0..<3 {
                    pixels[index + channel] = UInt8(min((color[channel] * 255).rounded(), alpha))
                }
                pixels[index + 3] = UInt8(alpha)
            }
        }

        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: image, scale: scale, orientation: .up)
    }
}

extension StillWeather {
    /// Returns `nil` for a launch whose time is not known, since its sky is plain.
    init?(launch: Launch) {
        guard let solarDay = SolarDay(launch: launch) else { return nil }
        self.init(solarDay: solarDay, scene: WeatherScene(weather: launch.weather), seed: launch.weatherSeed)
    }
}

// MARK: - Drawing

private struct Painter {
    let size: SIMD2<Float>
    let noise: Noise
    let seed: Float

    let sun: SIMD2<Float>
    let sunBrightness: Float
    /// The most the sun may cover the sky.
    let sunLimit: Float
    let sunColor: SIMD3<Float>
    let starBrightness: Float

    let cloudCover: Float
    let cloudReach: Float
    let cloudLight: SIMD3<Float>
    let cloudShade: SIMD3<Float>
    let wind: Float

    let rain: Float
    let snow: Float
    let hail: Float
    let lightning: Float
    let haze: Float
    let hazeColor: SIMD3<Float>

    /// The size of the sun's glow and of the clouds, as in a list row.
    private let glowSize: Float = 150
    private let scale: Float = 0.6

    init(_ weather: StillWeather, size: SIMD2<Float>, noise: Noise) {
        let (solarDay, scene) = (weather.solarDay, weather.scene)
        let palette = WeatherPalette(scene: scene, solarDay: solarDay)
        self.size = size
        self.noise = noise
        seed = Float(weather.seed)

        // The sun is to the right of the countdown. It is a soft glow behind the name, which is at the top.
        let sunY = Float(0.50 - 0.50 * solarDay.sunHeight)
        sun = size * SIMD2(Float(0.77 + 0.07 * solarDay.sunProgress), sunY)
        sunLimit = min(0.55 + max(-0.01 - sunY, sunY - 0.36, 0) * 15, 1)
        sunBrightness = solarDay.isSunUp ? Float(scene.clearness) : 0
        sunColor = SIMD3<Float>(palette.sun)
        starBrightness = solarDay.isNight && scene.clearness > 0.05 ? Float(scene.clearness) : 0

        cloudCover = Float(scene.cloudCover)
        cloudReach = Float(0.75 + 0.45 * scene.overcast)
        cloudLight = SIMD3<Float>(palette.cloudLight)
        cloudShade = SIMD3<Float>(palette.cloudShade)
        wind = Float(scene.wind)

        rain = Float(scene.rain)
        snow = Float(scene.snow)
        hail = Float(scene.hail)
        lightning = Float(scene.lightning)
        haze = Float(scene.haze)
        hazeColor = SIMD3<Float>(palette.haze) * SIMD3(0.75, 0.78, 0.83)
    }

    /// The premultiplied color to put over the sky.
    func color(at position: SIMD2<Float>) -> SIMD4<Float> {
        let uv = position / size
        var result = SIMD4<Float>(repeating: 0)

        if starBrightness > 0 {
            result = over(result, SIMD3(repeating: 1), star(at: position) * (1 - uv.y) * starBrightness)
        }
        if sunBrightness > 0 { result = drawSun(at: position) }
        if cloudCover > 0 { result = drawClouds(over: result, at: position, uv: uv) }

        if lightning > 0 {
            let light = lightning * 0.35
            result = over(result, SIMD3(0.80, 0.84, 1.0), light * 0.22 * (1 - uv.y * 0.6))
            result = over(result, SIMD3(0.93, 0.94, 1.0), saturate(bolt(at: uv) * lightning * 0.7))
        }

        if haze > 0 {
            let p = SIMD2(position.x, position.y * 2.6) / (300 * scale) + seed
            let banks = noise.at(p + noise.at(p * 0.7).y * 0.8).x
            let even = mix(0.55, 0.85, haze)
            let amount = haze * saturate(even + (banks - 0.5) * mix(0.9, 0.4, haze) + uv.y * 0.30)
            result = over(result, hazeColor * (0.90 + 0.2 * banks), amount)
        }

        if rain > 0 {
            var drops: Float = 0
            for i in 0..<4 {
                let depth = Float(i) / 3
                drops += rainLayer(position, amount: rain * mix(0.75, 0.45, depth), depth: depth, seed: seed + Float(i) * 3)
            }
            result = over(result, SIMD3(0.82, 0.88, 0.96), min(drops, 0.7))
        }
        if snow > 0 {
            var flakes: Float = 0
            for i in 0..<6 {
                let depth = Float(i) / 5
                flakes += snowLayer(position, amount: snow * mix(1, 0.85, depth), depth: depth, seed: seed + Float(i) * 3)
            }
            result = over(result, SIMD3(repeating: 1), min(flakes, 0.6))
        }
        if hail > 0 {
            var stones: Float = 0
            for i in 0..<3 {
                stones += hailLayer(position, amount: hail * 0.5, depth: Float(i) / 2, seed: seed + Float(i) * 3)
            }
            result = over(result, SIMD3(0.95, 0.97, 1.0), min(stones, 0.85))
        }

        // A little noise hides the steps in the soft gradients.
        let grain = (hash1(position * 3) - 0.5) / 255 * result.w
        return result + SIMD4(grain, grain, grain, 0)
    }

    private func drawSun(at position: SIMD2<Float>) -> SIMD4<Float> {
        let toSun = sun - position
        let distance = simd_length(toSun)
        let d = distance / glowSize
        let disc = exp(-d * d * 60) * sunLimit
        var glow = 0.55 * exp(-d * 4) + 0.28 * exp(-d * 1.2)
        let direction = toSun / max(distance, 0.001)
        let rays = valueNoise(direction * 3 + 20) * valueNoise(direction * 6 + 50)
        glow += rays * 0.32 * exp(-d * 1.8)
        let strength = (disc + glow) * sunBrightness
        let amount = saturate(strength / (1 + strength * (1 / sunLimit - 1)))
        let color = mix(sunColor, SIMD3(repeating: 1), disc)
        return SIMD4(color * amount, amount)
    }

    private func drawClouds(over base: SIMD4<Float>, at position: SIMD2<Float>, uv: SIMD2<Float>) -> SIMD4<Float> {
        let toSun = sun - position
        let toLight = simd_normalize(SIMD2(toSun.x * 0.4, -abs(toSun.y) - 60))
        let reach = 1 - smoothstep(cloudReach * 0.45, cloudReach, uv.y)

        // A high, thin layer behind a low, full one.
        let farPoint = SIMD2(position.x, position.y * 1.9) / (330 * scale) + seed * 3.1
        let nearPoint = SIMD2(position.x, position.y * 1.55) / (215 * scale) + (seed * 7.7 + 40)
        let far = cloudLayer(farPoint, toLight: toLight, cover: cloudCover * 0.85)
        let near = cloudLayer(nearPoint, toLight: toLight, cover: cloudCover * (0.55 + 0.45 * reach))

        let sunThrough = sunBrightness * exp(-simd_length(toSun) / (glowSize * 0.9))
        let opacity: Float = 0.95

        let farColor = mix(cloudShade, cloudLight, 0.35 + 0.65 * far.light) + sunColor * (sunThrough * 0.25)
        let result = over(base, saturate(farColor), far.density * 0.6 * opacity * mix(0.25, 1, reach))

        let nearGlow = sunThrough * 0.22 * (1 - near.density * 0.6)
        let nearColor = mix(cloudShade, cloudLight, near.light) + sunColor * nearGlow
        return over(result, saturate(nearColor), near.density * opacity * reach)
    }

    private func cloudLayer(_ p: SIMD2<Float>, toLight: SIMD2<Float>, cover: Float) -> (density: Float, light: Float) {
        let bend = noise.at(p * 0.8)
        let q = p + (SIMD2(bend.x, bend.y) - 0.5) * 0.75
        let detail = noise.at(q * 3.1 + 2.7)
        let field = noise.at(q).x * 0.74 + detail.y * 0.18 + detail.z * 0.08

        let threshold = mix(0.80, 0.10, cover)
        let density = smoothstep(threshold, threshold + mix(0.30, 0.45, cover), field)
        guard density > 0 else { return (0, 1) }
        let nearer = noise.at(q + toLight * 0.26).x
        return (density, saturate(0.66 + (field - nearer) * 1.05 - density * 0.22))
    }

    /// Up to one star in each square of a grid.
    private func star(at position: SIMD2<Float>) -> Float {
        let cell: Float = 26
        let id = floor(position / cell)
        let random = hash2(id + seed * 13)
        guard hash1(id + seed * 5 + 0.5) < 0.7 else { return 0 }
        let radius = 0.4 + 1.0 * random.x * random.y
        let distance = simd_length(position - (id + 0.1 + 0.8 * random) * cell)
        return (1 - smoothstep(radius * 0.5, radius + 0.5, distance)) * (0.5 + 0.5 * random.y)
    }

    private func bolt(at uv: SIMD2<Float>) -> Float {
        let random = hash2(SIMD2(3, seed + 9))
        let reach = 0.42 + 0.25 * random.y
        guard uv.y <= reach else { return 0 }
        let bends = noise.at(SIMD2(uv.y * 3, 5.1 + seed))
        // It strikes on the right, clear of the countdown and date.
        let path = 0.62 + 0.18 * random.x + (bends.x - 0.5) * 0.35 + (bends.z - 0.5) * 0.05
        let offset = abs(uv.x - path)
        let fade = 1 - smoothstep(reach * 0.55, reach, uv.y)
        return ((1 - smoothstep(0.001, 0.007, offset)) * 1.4 + exp(-offset * 22) * 0.35) * fade
    }

    private func rainLayer(_ position: SIMD2<Float>, amount: Float, depth: Float, seed: Float) -> Float {
        let cell = SIMD2(mix(9, 30, depth), mix(95, 260, depth))
        let x = position.x + position.y * (0.25 + wind) * 0.22
        let column = floor(x / cell.x)
        let y = position.y / cell.y + hash1(SIMD2(column, seed)) * 37
        let random = hash2(SIMD2(column + seed * 7, floor(y)))
        guard random.x <= amount else { return 0 }

        let width = mix(0.45, 1, depth)
        let offset = (fract(x / cell.x) - 0.5) * cell.x - (random.y - 0.5) * cell.x * 0.6
        let across = 1 - smoothstep(width * 0.3, width + 0.5, abs(offset))
        let along = fract(y)
        let length = 0.16 + 0.14 * random.y
        let streak = smoothstep(0.5 - length, 0.5, along) * (1 - smoothstep(0.5, 0.515, along))
        return across * streak * mix(0.22, 0.5, depth)
    }

    private func snowLayer(_ position: SIMD2<Float>, amount: Float, depth: Float, seed: Float) -> Float {
        let cell = mix(26, 92, depth)
        var p = position
        p.x += sin(p.y * 0.012 + seed) * 12 * (0.4 + depth)
        let id = floor(p / cell)
        let random = hash2(id + seed * 13)
        guard hash1(id + seed * 5 + 0.5) <= amount else { return 0 }

        let radius = mix(0.8, 3.4, depth) * (0.65 + 0.7 * random.x)
        let distance = simd_length((fract(p / cell) - (0.15 + 0.7 * random)) * cell)
        return (1 - smoothstep(radius * 0.25, radius * 1.25, distance)) * mix(0.45, 0.85, depth)
    }

    private func hailLayer(_ position: SIMD2<Float>, amount: Float, depth: Float, seed: Float) -> Float {
        let cell = SIMD2(mix(24, 58, depth), mix(60, 150, depth))
        let q = SIMD2(position.x + position.y * wind * 0.2, position.y) / cell
        let random = hash2(floor(q) + seed * 11)
        guard random.x <= amount else { return 0 }

        let offset = (fract(q) - (0.2 + 0.6 * SIMD2(random.y, random.x))) * cell
        let radius = mix(0.9, 2.3, depth)
        return (1 - smoothstep(radius * 0.6, radius * 1.2, simd_length(offset * SIMD2(1, 0.6)))) * mix(0.35, 0.75, depth)
    }
}

// MARK: - Noise

/// The repeating noise image that the shader reads too.
private struct Noise {
    static let shared = Noise()

    private let width: Int
    private let height: Int
    private let pixels: [UInt8]

    private init?() {
        guard let image = UIImage(named: "noise")?.cgImage, let space = image.colorSpace else { return nil }
        width = image.width
        height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard isDrawn else { return nil }
        self.pixels = pixels
    }

    /// One unit is an eighth of the image. Each value is from 0 to 1.
    func at(_ p: SIMD2<Float>) -> SIMD3<Float> {
        let point = p / 8 * SIMD2(Float(width), Float(height)) - 0.5
        let corner = floor(point)
        let blend = point - corner
        let (x, y) = (Int(corner.x), Int(corner.y))
        let top = mix(pixel(x, y), pixel(x + 1, y), blend.x)
        let bottom = mix(pixel(x, y + 1), pixel(x + 1, y + 1), blend.x)
        return mix(top, bottom, blend.y)
    }

    private func pixel(_ x: Int, _ y: Int) -> SIMD3<Float> {
        let column = ((x % width) + width) % width
        let row = ((y % height) + height) % height
        let index = (row * width + column) * 4
        return SIMD3(Float(pixels[index]), Float(pixels[index + 1]), Float(pixels[index + 2])) / 255
    }
}

// MARK: - Math from the shader

private func hash1(_ p: SIMD2<Float>) -> Float {
    var q = fract(SIMD3(p.x, p.y, p.x) * 0.1031)
    q += simd_dot(q, SIMD3(q.y, q.z, q.x) + 33.33)
    return fract((q.x + q.y) * q.z)
}

private func hash2(_ p: SIMD2<Float>) -> SIMD2<Float> {
    var q = fract(SIMD3(p.x, p.y, p.x) * SIMD3(0.1031, 0.1030, 0.0973))
    q += simd_dot(q, SIMD3(q.y, q.z, q.x) + 33.33)
    return fract((SIMD2(q.x, q.x) + SIMD2(q.y, q.z)) * SIMD2(q.z, q.y))
}

private func valueNoise(_ p: SIMD2<Float>) -> Float {
    let i = floor(p)
    let f = p - i
    let u = f * f * f * (f * (f * 6 - 15) + 10)
    let top = mix(hash1(i), hash1(i + SIMD2(1, 0)), u.x)
    let bottom = mix(hash1(i + SIMD2(0, 1)), hash1(i + SIMD2(1, 1)), u.x)
    return mix(top, bottom, u.y)
}

/// Puts `color` over what has been drawn so far. Colors are premultiplied.
private func over(_ base: SIMD4<Float>, _ color: SIMD3<Float>, _ alpha: Float) -> SIMD4<Float> {
    SIMD4(color * alpha, alpha) + base * (1 - alpha)
}

private func smoothstep(_ start: Float, _ end: Float, _ value: Float) -> Float {
    let t = saturate((value - start) / (end - start))
    return t * t * (3 - 2 * t)
}

private func mix(_ first: Float, _ second: Float, _ amount: Float) -> Float {
    first + (second - first) * amount
}

private func mix(_ first: SIMD3<Float>, _ second: SIMD3<Float>, _ amount: Float) -> SIMD3<Float> {
    first + (second - first) * amount
}

private func saturate(_ value: Float) -> Float {
    min(max(value, 0), 1)
}

private func saturate(_ value: SIMD3<Float>) -> SIMD3<Float> {
    simd_clamp(value, SIMD3(repeating: 0), SIMD3(repeating: 1))
}

private func fract(_ value: Float) -> Float {
    value - value.rounded(.down)
}

private func fract<V: SIMD>(_ value: V) -> V where V.Scalar == Float {
    value - value.rounded(.down)
}

private func floor<V: SIMD>(_ value: V) -> V where V.Scalar == Float {
    value.rounded(.down)
}

private func floor(_ value: Float) -> Float {
    value.rounded(.down)
}
