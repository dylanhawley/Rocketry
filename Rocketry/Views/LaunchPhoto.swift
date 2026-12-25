//
//  LaunchPhoto.swift
//  Rocketry
//

import ImageIO
import SwiftUI

/// The picture that stands for a launch's webcast.
///
/// Webcast thumbnails often have titles and logos on them, which look wrong when cropped and faded.
/// So the photo of the rocket comes first, and a thumbnail stands in when there is none.
@MainActor
enum LaunchPhoto {
    private static let cache = NSCache<NSURL, UIImage>()

    static func load(for details: LaunchDetailed) async -> UIImage? {
        for address in [details.image?.image_url, details.featuredVideo?.feature_image] {
            guard let url = address.flatMap({ URL(string: $0) }) else { continue }
            if let known = cache.object(forKey: url as NSURL) { return known }
            if let image = await download(url) {
                cache.setObject(image, forKey: url as NSURL)
                return image
            }
        }
        return nil
    }

    /// Photos can be much bigger than the screen, so this decodes a smaller copy.
    private nonisolated static func download(_ url: URL) async -> UIImage? {
        guard let (data, response) = try? await URLSession.shared.data(from: url),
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

/// A photo across the top of a launch's page that fades into the sky below it.
struct FadingPhoto: View {
    let image: UIImage

    var body: some View {
        Color.clear
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
            // Keeps the status bar and back button readable on a bright photo.
            .overlay {
                LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .center)
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.5),
                        .init(color: .black.opacity(0.7), location: 0.68),
                        .init(color: .black.opacity(0.2), location: 0.87),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .top, endPoint: .bottom)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
