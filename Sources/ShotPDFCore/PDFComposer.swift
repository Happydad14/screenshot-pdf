import CoreGraphics
import CoreText
import Foundation
import UniformTypeIdentifiers

/// Compact and Standard keep a screenshot's original PNG whenever it is
/// already smaller than the JPEG would be.
public enum ImageQuality: String, CaseIterable, Identifiable {
    /// JPEG 70 %, long edge at most 2400 px: smallest files.
    case compact
    /// JPEG 85 % at full resolution: sharp text, usually well under PNG's size.
    case standard
    /// The original pixels, losslessly compressed: largest files.
    case lossless

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .compact: return "Compact"
        case .standard: return "Standard"
        case .lossless: return "Lossless"
        }
    }

    var jpegQuality: Double? {
        switch self {
        case .compact: return 0.7
        case .standard: return 0.85
        case .lossless: return nil
        }
    }

    var maxLongEdge: Int? { self == .compact ? 2400 : nil }
}

public struct ComposeOptions {
    /// Stored in the PDF's metadata and used as the heading of the text file.
    public var title: String = "Screenshots"
    /// Adds an invisible, selectable text layer read with on-device OCR.
    public var recognizeText: Bool = true
    public var split = SplitOptions()
    public var quality: ImageQuality = .standard
    /// Page size per pixel. 0.5 treats screenshots as Retina (2x), so a page
    /// opens in Preview at the size it had on screen.
    public var pointsPerPixel: Double = 0.5
    /// Adds a bookmark per screenshot (its name), so Preview's sidebar and
    /// other readers can jump to one. Left out for a single screenshot.
    public var bookmarks: Bool = true

    public init() {}
}

public struct SourceImage {
    public let name: String
    /// Encoded image bytes (see `ImageLoading.prepare`).
    public let data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }
}

public struct PageInfo {
    public let sourceIndex: Int
    public let sourceName: String
    /// 1-based slice number and slice count within the source screenshot.
    public let part: Int
    public let parts: Int
    public let lines: [RecognizedLine]
}

public struct ComposeResult {
    public let url: URL
    public let pageCount: Int
    public let byteCount: Int
    public let pages: [PageInfo]
    /// The recognised text as Markdown, one section per page; nil without OCR.
    public let markdown: String?
}

public enum ComposeError: LocalizedError {
    case noImages
    case unreadableImage(String)
    case encodingFailed(String)
    case cannotCreatePDF(String)

    public var errorDescription: String? {
        switch self {
        case .noImages: return "There are no screenshots to put in the PDF."
        case .unreadableImage(let name): return "“\(name)” could not be read as an image."
        case .encodingFailed(let name): return "“\(name)” could not be compressed for the PDF."
        case .cannotCreatePDF(let path): return "Could not write a PDF at \(path)."
        }
    }
}

public enum PDFComposer {
    /// Writes one page per screenshot (or per slice of a very tall one), in
    /// order. Decoding, OCR and compression run in parallel; the PDF itself is
    /// written to a temporary file and moved into place only when complete.
    public static func compose(_ sources: [SourceImage], to url: URL,
                               options: ComposeOptions = ComposeOptions(),
                               progress: ((Int, Int) -> Void)? = nil) throws -> ComposeResult {
        guard !sources.isEmpty else { throw ComposeError.noImages }

        // Phase 1: decode, slice, OCR and compress each screenshot, at most
        // four at a time (each holds a full-size bitmap while it works).
        let state = WorkState(count: sources.count)
        let workers = min(sources.count, max(1, min(4, ProcessInfo.processInfo.activeProcessorCount)))
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            while let index = state.claim() {
                do {
                    let pages = try preparePages(index: index, source: sources[index], options: options)
                    let finished = state.store(pages, at: index)
                    progress?(finished, sources.count)
                } catch {
                    state.fail(error)
                }
            }
        }
        if let failure = state.failure { throw failure }
        let pages = state.results.flatMap { $0 ?? [] }

        // Phase 2: write the PDF, page by page, in order.
        let fileManager = FileManager.default
        let scratch = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                          appropriateFor: url, create: true)
        defer { try? fileManager.removeItem(at: scratch) }
        let temporary = scratch.appendingPathComponent(UUID().uuidString + ".pdf")

        var info: [String: Any] = [kCGPDFContextCreator as String: "Screenshot PDF"]
        if !options.title.isEmpty { info[kCGPDFContextTitle as String] = options.title }
        guard let context = CGContext(temporary as CFURL, mediaBox: nil, info as CFDictionary) else {
            throw ComposeError.cannotCreatePDF(url.path)
        }
        for page in pages {
            let size = CGSize(width: page.pixelSize.width * options.pointsPerPixel,
                              height: page.pixelSize.height * options.pointsPerPixel)
            let box = CGRect(origin: .zero, size: size)
            let boxBytes: Data = withUnsafeBytes(of: box) { Data($0) }
            guard let provider = CGDataProvider(data: page.imageData as CFData),
                  let image = page.isJPEG
                    ? CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
                    : CGImage(pngDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            else {
                context.closePDF()
                throw ComposeError.encodingFailed(page.info.sourceName)
            }
            context.beginPDFPage([kCGPDFContextMediaBox as String: boxBytes as CFData] as CFDictionary)
            context.interpolationQuality = .high
            context.draw(image, in: box)
            TextLayer.draw(page.info.lines, in: context, pageSize: size)
            context.endPDFPage()
        }
        if options.bookmarks, sources.count > 1 {
            // Core Graphics has no Swift spelling for this one, and it reports
            // no errors: the tests read the outline back.
            let scale = CGFloat(options.pointsPerPixel)
            let heights: [CGFloat] = pages.map { $0.pixelSize.height * scale }
            CGPDFContextSetOutline(context, Self.outline(pages: pages.map(\.info), heights: heights) as CFDictionary)
        }
        context.closePDF()

        if fileManager.fileExists(atPath: url.path) {
            _ = try fileManager.replaceItemAt(url, withItemAt: temporary)
        } else {
            try fileManager.moveItem(at: temporary, to: url)
        }

        let bytes = (try? fileManager.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        let infos = pages.map(\.info)
        let markdown = options.recognizeText
            ? Self.markdown(title: options.title, sourceCount: sources.count, pages: infos)
            : nil
        return ComposeResult(url: url, pageCount: pages.count, byteCount: bytes, pages: infos, markdown: markdown)
    }

    /// The PDF's bookmarks: one per screenshot, named after it, opening the
    /// top of its first page (a tall capture takes several pages).
    ///
    /// The shape Core Graphics takes, or it writes no outline at all: a root
    /// holding only the children; each child a title, a page number counted
    /// from 1, and a point on that page as a rect of no size.
    static func outline(pages: [PageInfo], heights: [CGFloat]) -> [String: Any] {
        var children: [[String: Any]] = []
        var seen = Set<Int>()
        for (offset, page) in pages.enumerated() where !seen.contains(page.sourceIndex) {
            seen.insert(page.sourceIndex)
            let top = offset < heights.count ? heights[offset] : 0
            children.append([
                kCGPDFOutlineTitle as String: Library.imageBaseName(page.sourceName),
                kCGPDFOutlineDestination as String: offset + 1,
                kCGPDFOutlineDestinationRect as String: CGRect(x: 0, y: top, width: 0, height: 0).dictionaryRepresentation,
            ])
        }
        return [kCGPDFOutlineChildren as String: children]
    }

    /// The recognised text, one section per page, for tools that read text
    /// more readily than PDFs (Codex, scripts).
    public static func markdown(title: String, sourceCount: Int, pages: [PageInfo]) -> String {
        var out = "# \(title)\n\n"
        out += "\(sourceCount) screenshot\(sourceCount == 1 ? "" : "s") → \(pages.count) PDF page\(pages.count == 1 ? "" : "s"). "
        out += "Text read on the Mac with Apple Vision OCR; check figures against the page images in the PDF. "
        out += "Pieces on the same row are joined with \" | \".\n"
        for (number, page) in pages.enumerated() {
            out += "\n## Page \(number + 1) — \(page.sourceName)"
            if page.parts > 1 { out += " (part \(page.part) of \(page.parts))" }
            out += "\n\n"
            let text = TextRecognition.readingOrder(page.lines)
            out += text.isEmpty ? "_(no text found)_\n" : text + "\n"
        }
        return out
    }

    /// Shared bookkeeping for the parallel phase; every access holds the lock.
    final class WorkState: @unchecked Sendable {
        private let lock = NSLock()
        private var next = 0
        private var done = 0
        private(set) var results: [[PreparedPage]?]
        private(set) var failure: Error?

        init(count: Int) {
            results = Array(repeating: nil, count: count)
        }

        /// The next screenshot to work on, or nil when all are taken or one failed.
        func claim() -> Int? {
            lock.lock()
            defer { lock.unlock() }
            guard failure == nil, next < results.count else { return nil }
            next += 1
            return next - 1
        }

        /// Records a finished screenshot; returns how many are done.
        func store(_ pages: [PreparedPage], at index: Int) -> Int {
            lock.lock()
            defer { lock.unlock() }
            results[index] = pages
            done += 1
            return done
        }

        func fail(_ error: Error) {
            lock.lock()
            defer { lock.unlock() }
            if failure == nil { failure = error }
        }
    }

    struct PreparedPage {
        let info: PageInfo
        let pixelSize: CGSize
        let imageData: Data
        let isJPEG: Bool
    }

    static func preparePages(index: Int, source: SourceImage, options: ComposeOptions) throws -> [PreparedPage] {
        guard let image = ImageLoading.decode(source.data) else {
            throw ComposeError.unreadableImage(source.name)
        }
        let rects = PageSplitter.slices(width: image.width, height: image.height, options: options.split)
        var pages: [PreparedPage] = []
        for (number, rect) in rects.enumerated() {
            let slice = rects.count == 1 ? image : (image.cropping(to: rect) ?? image)
            let lines = options.recognizeText ? TextRecognition.recognize(slice) : []

            let encoded: Data?
            let isJPEG: Bool
            if let quality = options.quality.jpegQuality {
                let jpeg = ImageLoading.flattened(slice, maxLongEdge: options.quality.maxLongEdge)
                    .flatMap { ImageLoading.encode($0, as: .jpeg, quality: quality) }
                // Flat UI screenshots (few colours, big empty areas) are often
                // smaller as the original PNG than as JPEG; never make a page
                // bigger by "compressing" it.
                if rects.count == 1, ImageLoading.isPNG(source.data),
                   source.data.count <= (jpeg?.count ?? Int.max) {
                    encoded = source.data
                    isJPEG = false
                } else {
                    encoded = jpeg
                    isJPEG = true
                }
            } else if rects.count == 1, ImageLoading.isPNG(source.data) {
                encoded = source.data
                isJPEG = false
            } else {
                encoded = ImageLoading.encode(slice, as: .png)
                isJPEG = false
            }
            guard let data = encoded else { throw ComposeError.encodingFailed(source.name) }

            let info = PageInfo(sourceIndex: index, sourceName: source.name,
                                part: number + 1, parts: rects.count, lines: lines)
            pages.append(PreparedPage(info: info,
                                      pixelSize: CGSize(width: slice.width, height: slice.height),
                                      imageData: data, isJPEG: isJPEG))
        }
        return pages
    }
}

/// Invisible text laid over each page image, the way scanners make PDFs
/// searchable: it can be selected, searched and extracted, and draws nothing.
enum TextLayer {
    static func draw(_ lines: [RecognizedLine], in context: CGContext, pageSize: CGSize) {
        guard !lines.isEmpty else { return }
        context.saveGState()
        context.setTextDrawingMode(.invisible)
        let fontKey = NSAttributedString.Key(kCTFontAttributeName as String)
        for line in lines {
            let rect = CGRect(x: line.box.minX * pageSize.width, y: line.box.minY * pageSize.height,
                              width: line.box.width * pageSize.width, height: line.box.height * pageSize.height)
            guard rect.width > 1, rect.height > 1 else { continue }
            let font = CTFontCreateWithName("Helvetica" as CFString, rect.height * 0.8, nil)
            let text = NSAttributedString(string: line.text, attributes: [fontKey: font])
            let ctLine = CTLineCreateWithAttributedString(text as CFAttributedString)
            let naturalWidth = CTLineGetTypographicBounds(ctLine, nil, nil, nil)
            guard naturalWidth > 0 else { continue }
            // Stretch or squeeze the line so it covers exactly the words in
            // the image; selection and search highlights then line up.
            context.textMatrix = CGAffineTransform(scaleX: rect.width / CGFloat(naturalWidth), y: 1)
            context.textPosition = CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.2)
            CTLineDraw(ctLine, context)
        }
        context.restoreGState()
    }
}
