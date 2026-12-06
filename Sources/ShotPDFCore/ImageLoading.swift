import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An image ready to queue: its encoded bytes (orientation already applied),
/// its size in pixels, a small thumbnail and a digest for spotting duplicates.
public struct PreparedImage {
    public let data: Data
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let thumbnail: CGImage
    public let digest: String
}

public enum ImageLoading {
    /// Accepts anything ImageIO can read: PNG, JPEG, HEIC, TIFF, GIF, BMP, WebP.
    /// PNG/JPEG/HEIC with normal orientation are kept byte for byte; anything
    /// else (TIFF from the clipboard, rotated iPhone photos) is re-encoded as
    /// PNG with the rotation applied, so every later step can ignore EXIF.
    public static func prepare(_ data: Data, thumbnailMaxPixel: Int = 360) -> PreparedImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let index = bestIndex(in: source),
              let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any],
              let rawWidth = (props[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
              let rawHeight = (props[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue,
              rawWidth > 0, rawHeight > 0
        else { return nil }

        let orientation = (props[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
        let type = CGImageSourceGetType(source) as String?
        let keepable: Set<String> = [UTType.png.identifier, UTType.jpeg.identifier, UTType.heic.identifier]
        let keepAsIs = orientation == 1 && index == 0 && type.map { keepable.contains($0) } == true

        var stored = data
        var width = rawWidth
        var height = rawHeight
        if (5...8).contains(orientation) { swap(&width, &height) }
        if !keepAsIs {
            guard let image = decode(source: source), let png = encode(image, as: .png) else { return nil }
            stored = png
            width = image.width
            height = image.height
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxPixel,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, index, thumbOptions as CFDictionary) else {
            return nil
        }
        return PreparedImage(data: stored, pixelWidth: width, pixelHeight: height,
                             thumbnail: thumbnail, digest: sha256(data))
    }

    /// Full-resolution image with EXIF orientation applied.
    public static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return decode(source: source)
    }

    static func decode(source: CGImageSource) -> CGImage? {
        guard let index = bestIndex(in: source) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any] ?? [:]
        let orientation = (props[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
        let width = (props[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue ?? 0
        let height = (props[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue ?? 0
        if orientation == 1 || width == 0 || height == 0 {
            return CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        // A "thumbnail" as large as the image is the cheapest way to get ImageIO
        // to apply the EXIF rotation for us.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    /// A TIFF from the clipboard can hold a 1x and a 2x copy; take the largest.
    static func bestIndex(in source: CGImageSource) -> Int? {
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        var best = 0
        var bestArea = -1
        for i in 0..<count {
            let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [String: Any] ?? [:]
            let w = (props[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue ?? 0
            let h = (props[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue ?? 0
            if w * h > bestArea {
                best = i
                bestArea = w * h
            }
        }
        return best
    }

    public static func encode(_ image: CGImage, as type: UTType, quality: Double? = nil) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else {
            return nil
        }
        var props: [CFString: Any] = [:]
        if let quality { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(destination, image, props as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Redraws `image` on white in sRGB, optionally shrinking it so its long
    /// edge is at most `maxLongEdge`. JPEG has no transparency, and a window
    /// capture (⇧⌘4 then Space) has a transparent drop shadow that would
    /// otherwise turn black.
    public static func flattened(_ image: CGImage, maxLongEdge: Int? = nil) -> CGImage? {
        var scale = 1.0
        if let maxLongEdge, max(image.width, image.height) > maxLongEdge {
            scale = Double(maxLongEdge) / Double(max(image.width, image.height))
        }
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        return context.makeImage()
    }

    public static func isPNG(_ data: Data) -> Bool {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47])
    }

    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The usual file extension for the image format of `data` ("png",
    /// "jpeg", "heic", "tiff"…), or nil when it isn't an image.
    public static func fileExtension(for data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              let type = UTType(identifier)
        else { return nil }
        return type.preferredFilenameExtension
    }

    /// True for files whose extension names an image type.
    public static func isImageFile(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return type.conforms(to: .image)
    }

    /// Image files directly inside a folder, in Finder's name order (screenshot
    /// names carry their timestamp, so that is also the order they were taken).
    public static func imageFiles(inFolder folder: URL) -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return contents
            .filter(isImageFile)
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    public static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }
}
