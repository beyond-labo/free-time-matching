import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Turns a chosen photo into the small square JPEG the server stores, and reads such a JPEG back.
enum ProfileImageCodec {
    static let side = 320
    /// The server's limit (backend-user-account-management 2.8).
    static let maximumBytes = 65_536
    private static let maximumReceivedSide = 1_024

    /// Crops the center square. Redrawing drops the photo's metadata, including where it was taken.
    static func prepare(_ photo: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(photo as CFData, nil),
              let (width, height) = size(of: source),
              // Decode only as much as a sharp center square needs, whatever the photo's shape.
              let image = thumbnail(of: source, maximumSide: min(side * max(width, height) / min(width, height) + 1, 4_096))
        else { return nil }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let square = CGSize(width: side, height: side)
        let rendered = UIGraphicsImageRenderer(size: square, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: square))
            let scale = max(square.width / image.size.width, square.height / image.size.height)
            let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(
                x: (square.width - drawn.width) / 2, y: (square.height - drawn.height) / 2,
                width: drawn.width, height: drawn.height
            ))
        }
        for quality in [0.8, 0.6, 0.4, 0.2] {
            if let jpeg = rendered.jpegData(compressionQuality: quality), jpeg.count <= maximumBytes { return jpeg }
        }
        return nil
    }

    /// Checks the size before decoding, so an image that expands to a huge bitmap is never opened.
    static func decode(_ jpeg: Data) -> UIImage? {
        guard jpeg.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              let (width, height) = size(of: source),
              max(width, height) <= maximumReceivedSide
        else { return nil }
        return thumbnail(of: source, maximumSide: side)
    }

    private static func size(of source: CGImageSource) -> (width: Int, height: Int)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        return (width, height)
    }

    private static func thumbnail(of source: CGImageSource, maximumSide: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumSide,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}
