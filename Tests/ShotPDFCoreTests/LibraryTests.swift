import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ShotPDFCore

final class LibraryTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("library-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Names

    func testFileNames() {
        let day = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 12, day: 2, hour: 12).date!
        XCTAssertEqual(Library.fileName(name: "Portfolio", folderName: "KKR", date: day), "KKR - Portfolio 2026-12-02")
        XCTAssertEqual(Library.fileName(name: "KKR portfolio", folderName: "KKR", date: day), "KKR portfolio 2026-12-02",
                       "no doubled folder name")
        XCTAssertEqual(Library.fileName(name: "", folderName: "KKR", date: day), "KKR 2026-12-02")
        XCTAssertEqual(Library.fileName(name: "  ", folderName: nil, date: nil), "Screenshots")
        XCTAssertEqual(Library.fileName(name: "Q3/Q4: update", folderName: nil, date: nil), "Q3-Q4- update")
    }

    func testSanitize() {
        XCTAssertEqual(Library.sanitize("..hidden"), "hidden")
        XCTAssertEqual(Library.sanitize("  a   b\n c "), "a b c")
        XCTAssertEqual(Library.sanitize("a/b:c"), "a-b-c")
        XCTAssertEqual(Library.sanitize(String(repeating: "x", count: 200)).count, 120)
    }

    func testUniqueURLAvoidsPDFsAndTextFiles() throws {
        try touch("Deck.pdf")
        XCTAssertEqual(Library.uniqueURL(base: "Deck", ext: "pdf", in: root).lastPathComponent, "Deck 2.pdf")
        try touch("Deck 2.md")
        XCTAssertEqual(Library.uniqueURL(base: "Deck", ext: "pdf", in: root, alsoFree: ["md"]).lastPathComponent, "Deck 3.pdf")
        XCTAssertEqual(Library.uniqueURL(base: "v2.1 notes", ext: "pdf", in: root).lastPathComponent, "v2.1 notes.pdf")
    }

    // MARK: Folder tree

    func testScanListsFoldersFirstThenPDFsNewestFirst() throws {
        try Library.createFolder(named: "Zeta", in: root)
        try Library.createFolder(named: "alpha", in: root)
        let old = try touch("Old.pdf")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: old.path)
        try touch("New.pdf")
        try touch("New.md")
        try touch("notes.txt")
        try touch(".hidden.pdf")

        let nodes = Library.scan(root)
        XCTAssertEqual(nodes.map(\.name), ["alpha", "Zeta", "New", "Old"])
        XCTAssertEqual(nodes[0].children?.count, 0, "an empty folder is still a folder")
        XCTAssertNil(nodes[2].children)
        XCTAssertTrue(nodes[2].hasText)
        XCTAssertFalse(nodes[3].hasText)
    }

    func testNestedFoldersAndRelativePath() throws {
        let kkr = try Library.createFolder(named: "KKR", in: root)
        let portfolio = try Library.createFolder(named: "Portfolio", in: kkr)
        try touch("KKR/Portfolio/List.pdf")
        let nodes = Library.scan(root)
        XCTAssertEqual(nodes.first?.children?.first?.children?.first?.name, "List")
        XCTAssertEqual(Library.relativeComponents(of: portfolio, root: root), ["KKR", "Portfolio"])
        XCTAssertEqual(Library.relativeComponents(of: root, root: root), [])
        XCTAssertTrue(Library.contains(portfolio, root: root))
        XCTAssertFalse(Library.contains(root, root: root))
    }

    func testCreateFolderNeverClobbers() throws {
        let first = try Library.createFolder(named: "Apollo", in: root)
        let second = try Library.createFolder(named: "Apollo", in: root)
        XCTAssertEqual(first.lastPathComponent, "Apollo")
        XCTAssertEqual(second.lastPathComponent, "Apollo 2")
        XCTAssertThrowsError(try Library.createFolder(named: "   ", in: root))
        XCTAssertEqual(try Library.createFolder(named: "Q3/Q4", in: root).lastPathComponent, "Q3-Q4")
    }

    // MARK: Changes

    func testRenameCarriesTheTextFile() throws {
        let pdf = try touch("Untitled.pdf")
        try touch("Untitled.md")
        let renamed = try Library.rename(pdf, to: "Blackstone - Real Estate")
        XCTAssertEqual(renamed.lastPathComponent, "Blackstone - Real Estate.pdf")
        XCTAssertTrue(exists("Blackstone - Real Estate.md"))
        XCTAssertFalse(exists("Untitled.pdf"))
        XCTAssertFalse(exists("Untitled.md"))
    }

    func testRenameRefusesToOverwriteButAllowsCaseChanges() throws {
        let a = try touch("a.pdf")
        try touch("b.pdf")
        XCTAssertThrowsError(try Library.rename(a, to: "b")) { error in
            XCTAssertEqual(error as? LibraryError, .alreadyExists("b.pdf"))
        }
        let upper = try Library.rename(a, to: "A")
        XCTAssertEqual(upper.lastPathComponent, "A.pdf")
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertTrue(names.contains("A.pdf"))
        XCTAssertFalse(names.contains("a.pdf"))
    }

    func testRenameFolder() throws {
        let folder = try Library.createFolder(named: "Sponsors", in: root)
        try touch("Sponsors/x.pdf")
        let renamed = try Library.rename(folder, to: "PE Sponsors")
        XCTAssertTrue(exists("PE Sponsors/x.pdf"))
        XCTAssertEqual(renamed.lastPathComponent, "PE Sponsors")
    }

    func testMoveCarriesTextFileAndAvoidsClashes() throws {
        let target = try Library.createFolder(named: "KKR", in: root)
        let pdf = try touch("Deck.pdf")
        try touch("Deck.md")
        try touch("KKR/Deck.pdf")
        let moved = try Library.move(pdf, into: target)
        XCTAssertEqual(moved.lastPathComponent, "Deck 2.pdf")
        XCTAssertTrue(exists("KKR/Deck 2.md"))
        XCTAssertFalse(exists("Deck.pdf"))
        XCTAssertEqual(try Library.move(moved, into: target), moved, "moving into its own folder changes nothing")
    }

    func testFolderCannotMoveIntoItself() throws {
        let outer = try Library.createFolder(named: "Outer", in: root)
        let inner = try Library.createFolder(named: "Inner", in: outer)
        XCTAssertThrowsError(try Library.move(outer, into: inner)) { error in
            XCTAssertEqual(error as? LibraryError, .intoItself)
        }
        XCTAssertThrowsError(try Library.move(outer, into: outer))
        let other = try Library.createFolder(named: "Other", in: root)
        let moved = try Library.move(inner, into: other)
        XCTAssertEqual(Library.relativeComponents(of: moved, root: root), ["Other", "Inner"])
    }

    func testCopyInLeavesTheOriginal() throws {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString).pdf")
        try Data("pdf".utf8).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        let copy = try Library.copyIn(outside, into: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
    }

    func testTrashTakesTheTextFile() throws {
        let pdf = try touch("Gone.pdf")
        try touch("Gone.md")
        try Library.trash(pdf)
        XCTAssertFalse(exists("Gone.pdf"))
        XCTAssertFalse(exists("Gone.md"))
    }

    // MARK: Screenshots in the library

    func testScanListsScreenshotsBesidePDFs() throws {
        try Library.createFolder(named: "KKR", in: root)
        let old = try touch("Old shot.png")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: old.path)
        try touch("Deck.pdf")
        try touch("Deck.md")
        try touch("photo.JPG")
        try touch("notes.txt")
        let nodes = Library.scan(root)
        XCTAssertEqual(nodes.first?.kind, .folder)
        XCTAssertEqual(Set(nodes.dropFirst().map(\.name)), ["Deck", "photo", "Old shot"])
        XCTAssertEqual(nodes.last?.name, "Old shot", "files newest first")
        XCTAssertEqual(nodes.first { $0.name == "Deck" }?.kind, .pdf)
        XCTAssertEqual(nodes.first { $0.name == "photo" }?.kind, .image)
        XCTAssertFalse(nodes.contains { $0.url.pathExtension == "md" || $0.url.pathExtension == "txt" })
    }

    func testScreenshotsNeverTakeAPDFsTextFile() throws {
        let folder = try Library.createFolder(named: "KKR", in: root)
        try touch("Logo.pdf")
        try touch("Logo.md")
        let image = try touch("Logo.png")
        let renamed = try Library.rename(image, to: "Header")
        XCTAssertEqual(renamed.lastPathComponent, "Header.png")
        XCTAssertTrue(exists("Logo.md"), "the PDF keeps its text file")
        XCTAssertFalse(exists("Header.md"))
        try Library.move(renamed, into: folder)
        XCTAssertTrue(exists("KKR/Header.png"))
        XCTAssertTrue(exists("Logo.md"))
        try Library.trash(root.appendingPathComponent("KKR/Header.png"))
        XCTAssertTrue(exists("Logo.md"))
    }

    func testAddImageKeepsTheNameAndFormatAndNeverOverwrites() throws {
        let png = try XCTUnwrap(ImageLoading.encode(smallImage(), as: .png))
        let jpeg = try XCTUnwrap(ImageLoading.encode(smallImage(), as: .jpeg, quality: 0.8))
        let first = try Library.addImage(png, named: "Screenshot 2026-12-06 at 10.15.32.png", into: root)
        XCTAssertEqual(first.lastPathComponent, "Screenshot 2026-12-06 at 10.15.32.png")
        let second = try Library.addImage(png, named: "Screenshot 2026-12-06 at 10.15.32.png", into: root)
        XCTAssertEqual(second.lastPathComponent, "Screenshot 2026-12-06 at 10.15.32 2.png")
        XCTAssertEqual(try Library.addImage(jpeg, named: "Pasted 10.15.32", into: root).lastPathComponent,
                       "Pasted 10.15.32.jpeg")
        XCTAssertEqual(try Library.addImage(png, named: "  ", into: root).lastPathComponent, "Screenshot.png")
        XCTAssertEqual(try Library.addImage(png, named: "Q3/Q4 chart", into: root).lastPathComponent, "Q3-Q4 chart.png")
        XCTAssertEqual(try Data(contentsOf: first), png)
    }

    func testImageBaseName() {
        XCTAssertEqual(Library.imageBaseName("Screenshot 2026-12-06 at 10.15.32.png"), "Screenshot 2026-12-06 at 10.15.32")
        XCTAssertEqual(Library.imageBaseName("photo.HEIC"), "photo")
        XCTAssertEqual(Library.imageBaseName("Pasted 10.15.32"), "Pasted 10.15.32")
        XCTAssertEqual(Library.imageBaseName("v2.1 notes"), "v2.1 notes")
        XCTAssertEqual(Library.imageBaseName(".png"), ".png")
    }

    func testCopyInTakesAWholeFolder() throws {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try Data("x".utf8).write(to: outside.appendingPathComponent("a.png"))
        let copy = try Library.copyIn(outside, into: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.appendingPathComponent("a.png").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.appendingPathComponent("a.png").path))
        let again = try Library.copyIn(outside, into: root)
        XCTAssertEqual(again.lastPathComponent, outside.lastPathComponent + " 2")
        let inner = try Library.createFolder(named: "Inner", in: copy)
        XCTAssertThrowsError(try Library.copyIn(copy, into: inner)) { error in
            XCTAssertEqual(error as? LibraryError, .intoItself)
        }
        XCTAssertTrue(Library.isImportable(outside))
        XCTAssertTrue(Library.isImportable(outside.appendingPathComponent("a.png")))
        XCTAssertFalse(Library.isImportable(root.appendingPathComponent("notes.txt")))
    }

    // MARK: Name suggestions

    func testSuggesterPrefersTheBiggestRealWords() {
        let lines = [
            RecognizedLine(text: "Revenue grew 14% in 2026", box: CGRect(x: 0.1, y: 0.70, width: 0.5, height: 0.02)),
            RecognizedLine(text: "$2.4B", box: CGRect(x: 0.1, y: 0.50, width: 0.2, height: 0.08)),
            RecognizedLine(text: "Acme Industrial Holdings", box: CGRect(x: 0.1, y: 0.85, width: 0.6, height: 0.05)),
            RecognizedLine(text: "OK", box: CGRect(x: 0.1, y: 0.95, width: 0.05, height: 0.09)),
        ]
        XCTAssertEqual(NameSuggester.suggest(from: lines, imageHeight: 1000), "Acme Industrial Holdings")
        XCTAssertNil(NameSuggester.suggest(from: [], imageHeight: 1000))
    }

    func testSuggesterReadsAHeadingFromARealImage() throws {
        let image = headingImage(heading: "Northwind Capital Partners", body: ["Fund IV portfolio overview", "Investments by sector and year"])
        let data = try XCTUnwrap(ImageLoading.encode(image, as: .png))
        let name = try XCTUnwrap(NameSuggester.suggest(forImageData: data))
        XCTAssertTrue(name.localizedCaseInsensitiveContains("Northwind"), "suggested: \(name)")
    }

    // MARK: Helpers

    // MARK: Saving part of the list, and what the action panel shows

    func testSaveScopeTakesTheSelectedRowsInListOrder() {
        let ids = ["a", "b", "c", "d"]
        XCTAssertEqual(BatchSelection.scope(of: ids, selected: ["d", "b"]),
                       BatchSelection.Scope(indices: [1, 3], isPartial: true))
        XCTAssertEqual(BatchSelection.scope(of: ids, selected: []),
                       BatchSelection.Scope(indices: [0, 1, 2, 3], isPartial: false), "nothing selected: everything")
        XCTAssertEqual(BatchSelection.scope(of: ids, selected: Set(ids)),
                       BatchSelection.Scope(indices: [0, 1, 2, 3], isPartial: false), "all selected: everything")
        XCTAssertEqual(BatchSelection.scope(of: ids, selected: ["gone"]),
                       BatchSelection.Scope(indices: [0, 1, 2, 3], isPartial: false), "a removed row doesn't count")
        XCTAssertEqual(BatchSelection.scope(of: ids, selected: ["gone", "a"]),
                       BatchSelection.Scope(indices: [0], isPartial: true))
        XCTAssertEqual(BatchSelection.scope(of: [String](), selected: ["a"]),
                       BatchSelection.Scope(indices: [], isPartial: false))
    }

    func testCountLabel() {
        XCTAssertEqual(BatchSelection.countLabel(saving: 3, of: 8), "3 of 8 screenshots")
        XCTAssertEqual(BatchSelection.countLabel(saving: 8, of: 8), "8 screenshots")
        XCTAssertEqual(BatchSelection.countLabel(saving: 1, of: 1), "1 screenshot")
    }

    func testDetailsCountPagesAndPixels() throws {
        let png = try XCTUnwrap(ImageLoading.encode(smallImage(), as: .png))
        let image = root.appendingPathComponent("shot.png")
        try png.write(to: image)
        let imageDetails = Library.details(of: image)
        XCTAssertEqual(imageDetails.pixelWidth, 40)
        XCTAssertEqual(imageDetails.pixelHeight, 30)
        XCTAssertEqual(imageDetails.byteCount, png.count)
        XCTAssertNil(imageDetails.pageCount)

        let pdf = root.appendingPathComponent("two.pdf")
        var options = ComposeOptions()
        options.recognizeText = false
        _ = try PDFComposer.compose([SourceImage(name: "one", data: png), SourceImage(name: "two", data: png)],
                                    to: pdf, options: options)
        let pdfDetails = Library.details(of: pdf)
        XCTAssertEqual(pdfDetails.pageCount, 2)
        XCTAssertGreaterThan(pdfDetails.byteCount, 0)
        XCTAssertNil(pdfDetails.pixelWidth)

        XCTAssertEqual(Library.details(of: root.appendingPathComponent("missing.pdf")),
                       FileDetails(byteCount: 0))
    }

    @discardableResult
    func touch(_ relative: String) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try Data("x".utf8).write(to: url)
        return url
    }

    func exists(_ relative: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(relative).path)
    }

    func smallImage() -> CGImage {
        let context = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        return context.makeImage()!
    }

    func headingImage(heading: String, body: [String]) -> CGImage {
        let width = 1600, height = 1000
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        func draw(_ text: String, size: CGFloat, y: CGFloat) {
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes) as CFAttributedString)
            context.textPosition = CGPoint(x: 60, y: y)
            CTLineDraw(line, context)
        }
        draw(heading, size: 80, y: CGFloat(height) - 140)
        for (index, text) in body.enumerated() {
            draw(text, size: 30, y: CGFloat(height) - 260 - CGFloat(index) * 60)
        }
        return context.makeImage()!
    }
}
