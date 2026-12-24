// Deploy Center — how a fetched icon is decoded, and the colours of the letter tile without one.

import AppKit
import ImageIO

enum LogoDecode {
    /// A tile is small: a bitmap larger than this is scaled down once, so a big icon does not stay
    /// in memory at full size.
    static let maxPixels = 256

    static func image(_ data: Data) -> NSImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        // One large picture only: an .ico holds several sizes (AppKit picks one), an SVG none.
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) == 1,
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
              max(w, h) > maxPixels,
              let small = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
        else { return NSImage(data: data) }
        return NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height))
    }

    /// Red, green, blue of the tile behind a white letter: each at least 4.5 to 1 against it.
    static let tiles: [(r: Double, g: Double, b: Double)] = [
        (0.00, 0.38, 0.80), (0.50, 0.24, 0.68), (0.74, 0.11, 0.38), (0.69, 0.31, 0.00), (0.00, 0.43, 0.49),
        (0.30, 0.28, 0.69), (0.10, 0.47, 0.20), (0.75, 0.15, 0.12), (0.00, 0.45, 0.40), (0.00, 0.42, 0.56),
    ]
}
