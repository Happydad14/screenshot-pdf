// shotpdf — the app's PDF engine from the command line, so Claude Code (or a
// script) on the Mac can build or check a PDF without the window.
//
//   shotpdf -o out.pdf [--title T] [--no-ocr] [--no-split]
//           [--quality compact|standard|lossless] [--text out.md] IMAGE|FOLDER...
//   shotpdf --inspect file.pdf      page count and the text on each page
import Foundation
import PDFKit
import ShotPDFCore

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(code)
}

let usage = """
usage: shotpdf -o OUT.pdf [--title TITLE] [--no-ocr] [--no-split]
               [--quality compact|standard|lossless] [--text OUT.md] IMAGE|FOLDER...
       shotpdf --inspect FILE.pdf
"""

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.first == "--inspect" {
    guard arguments.count == 2 else { fail(usage, code: 2) }
    guard let document = PDFDocument(url: URL(fileURLWithPath: arguments[1])) else {
        fail("Could not open \(arguments[1]) as a PDF")
    }
    print("pages: \(document.pageCount)")
    for index in 0..<document.pageCount {
        let page = document.page(at: index)
        let size = page?.bounds(for: .mediaBox).size ?? .zero
        print("--- page \(index + 1) (\(Int(size.width))×\(Int(size.height)) pt) ---")
        print(page?.string ?? "")
    }
    exit(0)
}

var output: String?
var textPath: String?
var title: String?
var options = ComposeOptions()
var inputs: [String] = []

var position = 0
func nextValue(_ flag: String) -> String {
    position += 1
    guard position < arguments.count else { fail("\(flag) needs a value\n\(usage)", code: 2) }
    return arguments[position]
}

while position < arguments.count {
    let argument = arguments[position]
    switch argument {
    case "-o", "--output": output = nextValue(argument)
    case "--title": title = nextValue(argument)
    case "--text": textPath = nextValue(argument)
    case "--no-ocr": options.recognizeText = false
    case "--no-split": options.split.enabled = false
    case "--quality":
        let value = nextValue(argument)
        guard let quality = ImageQuality(rawValue: value) else { fail("unknown quality \(value)\n\(usage)", code: 2) }
        options.quality = quality
    case "-h", "--help":
        print(usage)
        exit(0)
    default:
        if argument.hasPrefix("-") { fail("unknown option \(argument)\n\(usage)", code: 2) }
        inputs.append(argument)
    }
    position += 1
}

guard let outputPath = output else { fail(usage, code: 2) }
guard !inputs.isEmpty else { fail("no images given\n\(usage)", code: 2) }
if textPath != nil && !options.recognizeText { fail("--text needs OCR; drop --no-ocr", code: 2) }

var sources: [SourceImage] = []
for path in inputs {
    let url = URL(fileURLWithPath: path)
    let files = ImageLoading.isFolder(url) ? ImageLoading.imageFiles(inFolder: url) : [url]
    for file in files {
        guard let data = try? Data(contentsOf: file), let prepared = ImageLoading.prepare(data) else {
            fail("not a readable image: \(file.path)")
        }
        sources.append(SourceImage(name: file.lastPathComponent, data: prepared.data))
    }
}
guard !sources.isEmpty else { fail("no images found") }

let outputURL = URL(fileURLWithPath: outputPath)
options.title = title ?? outputURL.deletingPathExtension().lastPathComponent

do {
    let result = try PDFComposer.compose(sources, to: outputURL, options: options)
    if let textPath, let markdown = result.markdown {
        try markdown.write(to: URL(fileURLWithPath: textPath), atomically: true, encoding: .utf8)
    }
    let size = ByteCountFormatter.string(fromByteCount: Int64(result.byteCount), countStyle: .file)
    print("Wrote \(outputURL.path): \(result.pageCount) pages from \(sources.count) images, \(size)")
} catch {
    fail("shotpdf: \(error.localizedDescription)")
}
