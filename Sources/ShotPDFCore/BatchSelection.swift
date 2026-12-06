import CoreGraphics
import Foundation
import ImageIO

/// Which screenshots a save takes: the selected ones, in list order, or the
/// whole list when nothing (or everything) is selected.
public enum BatchSelection {
    public struct Scope: Equatable {
        /// Positions in the list, ascending.
        public let indices: [Int]
        /// True when only part of the list is saved.
        public let isPartial: Bool
    }

    public static func scope<ID: Hashable>(of ids: [ID], selected: Set<ID>) -> Scope {
        let chosen = ids.indices.filter { selected.contains(ids[$0]) }
        if chosen.isEmpty || chosen.count == ids.count {
            return Scope(indices: Array(ids.indices), isPartial: false)
        }
        return Scope(indices: chosen, isPartial: true)
    }

    /// "8 screenshots", or "3 of 8 screenshots" for part of the list.
    public static func countLabel(saving: Int, of total: Int) -> String {
        let noun = "screenshot\(total == 1 ? "" : "s")"
        return saving < total ? "\(saving) of \(total) \(noun)" : "\(total) \(noun)"
    }
}

/// What the sidebar's action panel says about a file.
public struct FileDetails: Equatable {
    public let byteCount: Int
    /// PDFs only.
    public let pageCount: Int?
    /// Images only.
    public let pixelWidth: Int?
    public let pixelHeight: Int?

    public init(byteCount: Int, pageCount: Int? = nil, pixelWidth: Int? = nil, pixelHeight: Int? = nil) {
        self.byteCount = byteCount
        self.pageCount = pageCount
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

extension Library {
    /// Size, plus pages for a PDF or pixels for an image. Reads only the
    /// file's header, not its contents.
    public static func details(of url: URL) -> FileDetails {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let bytes = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        if isPDF(url) {
            let pages = CGPDFDocument(url as CFURL)?.numberOfPages
            return FileDetails(byteCount: bytes, pageCount: pages)
        }
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
           let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue {
            return FileDetails(byteCount: bytes, pixelWidth: width, pixelHeight: height)
        }
        return FileDetails(byteCount: bytes)
    }
}
