import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import ShotPDFCore

final class ShotPDFCoreTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("shotpdf-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Splitting

    func testOrdinaryScreenshotsStayWhole() {
        let options = SplitOptions()
        XCTAssertEqual(PageSplitter.pageCount(width: 2880, height: 1800, options: options), 1) // Mac full screen
        XCTAssertEqual(PageSplitter.pageCount(width: 1179, height: 2556, options: options), 1) // iPhone
        XCTAssertEqual(PageSplitter.pageCount(width: 1000, height: 5000, options: SplitOptions(enabled: false)), 1)
    }

    func testTallCaptureSplitsWithOverlapAndNoSliver() {
        let rects = PageSplitter.slices(width: 1000, height: 5000, options: SplitOptions())
        XCTAssertGreaterThan(rects.count, 2)
        XCTAssertEqual(rects.first?.minY, 0)
        XCTAssertEqual(rects.last?.maxY, 5000)
        for (a, b) in zip(rects, rects.dropFirst()) {
            XCTAssertLessThan(b.minY, a.maxY, "neighbouring slices overlap")
        }
        // 1400-px slices stepping 1344 px: tops at 0, 1344, 2688, 4032.
        XCTAssertEqual(rects.count, 4)
        XCTAssertTrue(rects.allSatisfy { $0.height >= 1400 * 0.3 })
        // A remainder under 30 % of a slice folds into the previous page.
        let folded = PageSplitter.slices(width: 1000, height: 4200, options: SplitOptions())
        XCTAssertEqual(folded.last?.maxY, 4200)
        XCTAssertTrue(folded.allSatisfy { $0.height >= 1400 * 0.3 })
    }

    // MARK: Loading

    func testPrepareKeepsPNGBytesAndMakesThumbnail() throws {
        let png = try XCTUnwrap(ImageLoading.encode(textImage(["Keep me"], width: 1600, height: 1000), as: .png))
        let prepared = try XCTUnwrap(ImageLoading.prepare(png))
        XCTAssertEqual(prepared.data, png)
        XCTAssertEqual(prepared.pixelWidth, 1600)
        XCTAssertEqual(prepared.pixelHeight, 1000)
        XCTAssertLessThanOrEqual(max(prepared.thumbnail.width, prepared.thumbnail.height), 360)
        XCTAssertEqual(prepared.digest.count, 64)
    }

    func testPrepareAppliesEXIFRotation() throws {
        let image = textImage(["Rotated"], width: 1200, height: 800)
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let prepared = try XCTUnwrap(ImageLoading.prepare(data as Data))
        XCTAssertEqual(prepared.pixelWidth, 800)
        XCTAssertEqual(prepared.pixelHeight, 1200)
        XCTAssertTrue(ImageLoading.isPNG(prepared.data), "re-encoded upright")
    }

    func testNonImageIsRejected() {
        XCTAssertNil(ImageLoading.prepare(Data("not an image".utf8)))
    }

    // MARK: Composing

    func testPagesKeepOrderAndCarrySearchableText() throws {
        let words = ["ALPHA", "BRAVO", "CHARLIE"]
        let sources = try words.map { word in
            try source(word, textImage(["Portfolio page \(word)", "Revenue 2026 growth 14%"], width: 1600, height: 1000))
        }
        let url = folder.appendingPathComponent("order.pdf")
        let result = try PDFComposer.compose(sources, to: url)
        XCTAssertEqual(result.pageCount, 3)
        let document = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(document.pageCount, 3)
        for (index, word) in words.enumerated() {
            let text = document.page(at: index)?.string ?? ""
            XCTAssertTrue(text.localizedCaseInsensitiveContains(word), "page \(index + 1) text was: \(text)")
        }
        XCTAssertEqual(document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, "Screenshots")
    }

    func testSmallScreenTextIsRecognised() throws {
        // 22-px text on a 1600×2200 image: about 1 % of the height, well under
        // Vision's default minimum text height.
        let image = textImage(["Fund IV closed at 2.4 billion"], width: 1600, height: 2200, fontSize: 22)
        let lines = TextRecognition.recognize(image)
        let text = lines.map(\.text).joined(separator: " ")
        XCTAssertTrue(text.localizedCaseInsensitiveContains("Fund IV"), "recognised: \(text)")
    }

    func testTallCaptureIsSplitTopFirst() throws {
        let image = textImage(["TOPWORD heading"], width: 1000, height: 5000, bottomLine: "BOTTOMWORD footer")
        let url = folder.appendingPathComponent("tall.pdf")
        let result = try PDFComposer.compose([try source("tall.png", image)], to: url)
        XCTAssertGreaterThan(result.pageCount, 2)
        let document = try XCTUnwrap(PDFDocument(url: url))
        let first = document.page(at: 0)?.string ?? ""
        let last = document.page(at: document.pageCount - 1)?.string ?? ""
        XCTAssertTrue(first.localizedCaseInsensitiveContains("TOPWORD"), "first page: \(first)")
        XCTAssertTrue(last.localizedCaseInsensitiveContains("BOTTOMWORD"), "last page: \(last)")

        var whole = ComposeOptions()
        whole.split.enabled = false
        let single = try PDFComposer.compose([try source("tall.png", image)], to: folder.appendingPathComponent("whole.pdf"), options: whole)
        XCTAssertEqual(single.pageCount, 1)
    }

    func testEachScreenshotGetsABookmark() throws {
        var options = ComposeOptions()
        options.recognizeText = false
        options.title = "Deck"
        let sources = [
            try source("KKR cover.png", textImage(["one"], width: 800, height: 500)),
            try source("Scrolling capture", textImage(["two"], width: 1000, height: 5000)),
            try source("Vista funds.png", textImage(["three"], width: 800, height: 500)),
        ]
        let url = folder.appendingPathComponent("bookmarks.pdf")
        let result = try PDFComposer.compose(sources, to: url, options: options)
        XCTAssertGreaterThan(result.pageCount, 3)
        let document = try XCTUnwrap(PDFDocument(url: url))
        let raw = String(describing: PDFComposer.outline(title: "Deck", pages: result.pages))
        let root = try XCTUnwrap(document.outlineRoot, "no outline in the PDF: \(raw)")
        XCTAssertEqual(root.numberOfChildren, 3, "outline: \(raw)")
        let children = (0..<root.numberOfChildren).compactMap { root.child(at: $0) }
        XCTAssertEqual(children.map(\.label), ["KKR cover", "Scrolling capture", "Vista funds"])
        let targets = children.map { child in child.destination?.page.map { document.index(for: $0) } ?? -1 }
        XCTAssertEqual(targets, [0, 1, result.pageCount - 1], "each bookmark opens its screenshot's first page; outline: \(raw)")

        // One screenshot needs no bookmarks, and they can be turned off.
        let single = folder.appendingPathComponent("single.pdf")
        _ = try PDFComposer.compose([sources[0]], to: single, options: options)
        XCTAssertNil(PDFDocument(url: single)?.outlineRoot)
        options.bookmarks = false
        let plain = folder.appendingPathComponent("plain.pdf")
        _ = try PDFComposer.compose(sources, to: plain, options: options)
        XCTAssertNil(PDFDocument(url: plain)?.outlineRoot)
    }

    func testTextLayerDrawsNothing() throws {
        let image = textImage(["Invisible layer check", "Second line of text"], width: 1600, height: 1000)
        var withText = ComposeOptions()
        withText.quality = .lossless
        var without = withText
        without.recognizeText = false
        let a = folder.appendingPathComponent("with.pdf")
        let b = folder.appendingPathComponent("without.pdf")
        let result = try PDFComposer.compose([try source("x", image)], to: a, options: withText)
        XCTAssertFalse(result.pages[0].lines.isEmpty, "OCR found text, so a text layer was written")
        _ = try PDFComposer.compose([try source("x", image)], to: b, options: without)
        let pixelsA = try render(a)
        let pixelsB = try render(b)
        XCTAssertEqual(pixelsA.count, pixelsB.count)
        let differing = zip(pixelsA, pixelsB).filter { abs(Int($0) - Int($1)) > 8 }.count
        XCTAssertEqual(differing, 0, "the text layer changed \(differing) rendered bytes")
    }

    func testStandardQualityEmbedsJPEGAndFlattensTransparency() throws {
        // A window capture: transparent margin around an opaque window full of
        // photo-like detail, where JPEG beats PNG.
        let image = transparentWindowImage(width: 1200, height: 800)
        let url = folder.appendingPathComponent("jpeg.pdf")
        _ = try PDFComposer.compose([try source("window", image)], to: url)
        let bytes = try Data(contentsOf: url)
        XCTAssertNotNil(bytes.range(of: Data("/DCTDecode".utf8)), "JPEG data is embedded as-is")
        let pixels = try render(url, width: 120, height: 80)
        XCTAssertGreaterThan(pixels[0], 235, "transparent corner renders white, not black")
    }

    func testPhotoLikeContentShrinksAsJPEG() throws {
        let image = pixelNoiseImage(width: 1200, height: 900)
        let (compact, lossless) = try sizes(of: image, lossy: .compact)
        XCTAssertLessThan(compact, lossless / 2)
        let (standard, _) = try sizes(of: image, lossy: .standard)
        XCTAssertLessThan(standard, lossless / 2)
    }

    func testFlatScreenshotsNeverGrow() throws {
        // Big flat blocks compress better as PNG than as JPEG; the PNG is kept.
        let image = blockImage(width: 2000, height: 1400)
        let (compact, lossless) = try sizes(of: image, lossy: .compact)
        XCTAssertLessThanOrEqual(compact, lossless)
        let (standard, _) = try sizes(of: image, lossy: .standard)
        XCTAssertLessThanOrEqual(standard, lossless)
    }

    /// PDF sizes for one screenshot at a lossy quality and at lossless.
    func sizes(of image: CGImage, lossy: ImageQuality) throws -> (Int, Int) {
        var options = ComposeOptions()
        options.recognizeText = false
        options.quality = lossy
        var lossless = options
        lossless.quality = .lossless
        let a = try PDFComposer.compose([try source("s", image)], to: folder.appendingPathComponent("\(lossy.rawValue).pdf"), options: options)
        let b = try PDFComposer.compose([try source("s", image)], to: folder.appendingPathComponent("lossless.pdf"), options: lossless)
        return (a.byteCount, b.byteCount)
    }

    func testMarkdownHasOneSectionPerPage() throws {
        let sources = try ["ONE", "TWO"].map { try source("\($0).png", textImage(["Section \($0)"], width: 1400, height: 900)) }
        var options = ComposeOptions()
        options.title = "Coverage notes"
        let result = try PDFComposer.compose(sources, to: folder.appendingPathComponent("md.pdf"), options: options)
        let markdown = try XCTUnwrap(result.markdown)
        XCTAssertTrue(markdown.hasPrefix("# Coverage notes"))
        XCTAssertTrue(markdown.contains("## Page 1 — ONE.png"))
        XCTAssertTrue(markdown.contains("## Page 2 — TWO.png"))
        XCTAssertTrue(markdown.localizedCaseInsensitiveContains("Section TWO"))

        var noOCR = ComposeOptions()
        noOCR.recognizeText = false
        XCTAssertNil(try PDFComposer.compose(sources, to: folder.appendingPathComponent("plain.pdf"), options: noOCR).markdown)
    }

    func testReadingOrderJoinsRows() {
        let lines = [
            RecognizedLine(text: "Value A", box: CGRect(x: 0.6, y: 0.80, width: 0.2, height: 0.04)),
            RecognizedLine(text: "Label A", box: CGRect(x: 0.1, y: 0.80, width: 0.2, height: 0.04)),
            RecognizedLine(text: "Below", box: CGRect(x: 0.1, y: 0.60, width: 0.2, height: 0.04)),
        ]
        XCTAssertEqual(TextRecognition.readingOrder(lines), "Label A | Value A\nBelow")
    }

    func testEmptyInputThrows() {
        XCTAssertThrowsError(try PDFComposer.compose([], to: folder.appendingPathComponent("none.pdf")))
    }

    func testOverwritesAnExistingFile() throws {
        let url = folder.appendingPathComponent("again.pdf")
        try Data("old".utf8).write(to: url)
        var options = ComposeOptions()
        options.recognizeText = false
        _ = try PDFComposer.compose([try source("a", textImage(["Again"], width: 800, height: 600))], to: url, options: options)
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 1)
    }

    // MARK: Helpers

    func source(_ name: String, _ image: CGImage) throws -> SourceImage {
        SourceImage(name: name, data: try XCTUnwrap(ImageLoading.encode(image, as: .png)))
    }

    /// Black Helvetica on white, lines from the top; optional line at the bottom.
    func textImage(_ lines: [String], width: Int, height: Int, fontSize: CGFloat = 48,
                   bottomLine: String? = nil) -> CGImage {
        let context = bitmap(width: width, height: height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
        ]
        func draw(_ text: String, baseline: CGFloat) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes) as CFAttributedString)
            context.textPosition = CGPoint(x: 60, y: baseline)
            CTLineDraw(line, context)
        }
        for (index, text) in lines.enumerated() {
            draw(text, baseline: CGFloat(height) - 80 - CGFloat(index) * fontSize * 1.6)
        }
        if let bottomLine { draw(bottomLine, baseline: 60) }
        return context.makeImage()!
    }

    func transparentWindowImage(width: Int, height: Int) -> CGImage {
        let context = bitmap(width: width, height: height)
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(pixelNoiseImage(width: width - 200, height: height - 200),
                     in: CGRect(x: 100, y: 100, width: width - 200, height: height - 200))
        return context.makeImage()!
    }

    /// Every pixel random: incompressible for PNG, easy for JPEG.
    func pixelNoiseImage(width: Int, height: Int) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        arc4random_buf(context.data!, width * height * 4)
        return context.makeImage()!
    }

    /// 8×8 flat blocks of random colour: very compressible for PNG.
    func blockImage(width: Int, height: Int) -> CGImage {
        let context = bitmap(width: width, height: height)
        var generator = SystemRandomNumberGenerator()
        for y in stride(from: 0, to: height, by: 8) {
            for x in stride(from: 0, to: width, by: 8) {
                context.setFillColor(CGColor(red: .random(in: 0...1, using: &generator),
                                             green: .random(in: 0...1, using: &generator),
                                             blue: .random(in: 0...1, using: &generator), alpha: 1))
                context.fill(CGRect(x: x, y: y, width: 8, height: 8))
            }
        }
        return context.makeImage()!
    }

    func bitmap(width: Int, height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    /// Page 1 rendered on white into an RGBA buffer.
    func render(_ url: URL, width: Int = 400, height: Int = 250) throws -> [UInt8] {
        let document = try XCTUnwrap(CGPDFDocument(url as CFURL))
        let page = try XCTUnwrap(document.page(at: 1))
        let box = page.getBoxRect(.mediaBox)
        let context = bitmap(width: width, height: height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / box.width, y: CGFloat(height) / box.height)
        context.drawPDFPage(page)
        let data = try XCTUnwrap(context.data)
        let buffer = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height * 4)
        return Array(buffer)
    }
}
