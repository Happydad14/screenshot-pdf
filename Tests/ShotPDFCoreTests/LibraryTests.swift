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

    @discardableResult
    func touch(_ relative: String) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try Data("x".utf8).write(to: url)
        return url
    }

    func exists(_ relative: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(relative).path)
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
