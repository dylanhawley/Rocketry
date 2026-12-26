//
//  LaunchPhoto.swift
//  Rocketry
//

import ImageIO
import SwiftUI

/// The picture that stands for a launch's webcast.
///
/// Webcast thumbnails often have titles and logos on them, which look wrong when cropped.
/// So the photo of the rocket comes first, and a thumbnail stands in when there is none.
@MainActor
struct LaunchPhoto: Equatable {
    let image: UIImage
    /// Whether this is the webcast's thumbnail, which has to be shown whole.
    let isThumbnail: Bool

    private static let cache = NSCache<NSURL, UIImage>()

    private static func sources(for details: LaunchDetailed) -> [(url: URL, isThumbnail: Bool)] {
        [(details.image?.image_url, false), (details.featuredVideo?.feature_image, true)].compactMap { address, isThumbnail in
            address.flatMap { URL(string: $0) }.map { ($0, isThumbnail) }
        }
    }

    /// The picture if it was loaded before, so that a page can open with it in place.
    static func loaded(for details: LaunchDetailed) -> LaunchPhoto? {
        for source in sources(for: details) {
            if let image = cache.object(forKey: source.url as NSURL) {
                return LaunchPhoto(image: image, isThumbnail: source.isThumbnail)
            }
        }
        return nil
    }

    static func load(for details: LaunchDetailed) async -> LaunchPhoto? {
        if let known = loaded(for: details) { return known }
        for source in sources(for: details) {
            if let image = await download(source.url) {
                cache.setObject(image, forKey: source.url as NSURL)
                return LaunchPhoto(image: image, isThumbnail: source.isThumbnail)
            }
        }
        return nil
    }

    /// Photos can be much bigger than the screen, so this decodes a smaller copy.
    private nonisolated static func download(_ url: URL) async -> UIImage? {
        // The watch button waits for the photo, so a slow one is given up on.
        let request = URLRequest(url: url, timeoutInterval: 8)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1800
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

/// A picture across the top of a launch's page that fades into the sky below it.
///
/// A photo fills the space from the top of the screen. A thumbnail sits below the navigation bar,
/// in its own shape, so that nothing covers its lettering or cuts it off.
struct FadingPhoto: View {
    let photo: LaunchPhoto
    let width: CGFloat
    /// The height of the status and navigation bars.
    let topInset: CGFloat

    private static let photoHeight: CGFloat = 430
    private static let thumbnailWidth: CGFloat = 640

    /// How far down the watch button goes, from the top of the screen.
    static func clearance(for photo: LaunchPhoto, width: CGFloat, topInset: CGFloat) -> CGFloat {
        photo.isThumbnail ? topInset + min(width, thumbnailWidth) * 9 / 16 : 288
    }

    var body: some View {
        Group {
            if photo.isThumbnail {
                let shown = min(width, Self.thumbnailWidth)
                picture
                    .frame(width: shown, height: shown * 9 / 16)
                    .mask { fade([(0, 0), (0.1, 1), (0.85, 1), (1, 0)], from: .top, to: .bottom) }
                    .mask {
                        if shown < width {
                            fade([(0, 0), (0.1, 1), (0.9, 1), (1, 0)], from: .leading, to: .trailing)
                        } else {
                            Color.black
                        }
                    }
                    .padding(.top, topInset)
            } else {
                picture
                    .frame(width: width, height: Self.photoHeight)
                    // Keeps the status bar and back button readable on a bright photo.
                    .overlay {
                        LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .center)
                    }
                    .mask { fade([(0.5, 1), (0.68, 0.7), (0.87, 0.2), (1, 0)], from: .top, to: .bottom) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var picture: some View {
        Color.clear
            .overlay {
                Image(uiImage: photo.image)
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
    }

    private func fade(_ stops: [(location: Double, opacity: Double)], from start: UnitPoint, to end: UnitPoint) -> some View {
        LinearGradient(
            stops: stops.map { .init(color: .black.opacity($0.opacity), location: $0.location) },
            startPoint: start, endPoint: end)
    }
}
