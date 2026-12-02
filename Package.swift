// swift-tools-version:5.9
// Swift 5 language mode on purpose: the app is small and single-window, and
// Swift 6 strict concurrency would add noise without catching anything here.
import PackageDescription

let package = Package(
    name: "ScreenshotPDF",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "ScreenshotPDF", targets: ["ScreenshotPDF"]),
        .executable(name: "shotpdf", targets: ["shotpdf"]),
    ],
    targets: [
        // Image loading, page splitting, OCR (Apple Vision) and PDF writing.
        // No AppKit, so the tests and the command-line tool share it.
        .target(name: "ShotPDFCore"),
        // The Mac app (SwiftUI + AppKit).
        .executableTarget(name: "ScreenshotPDF", dependencies: ["ShotPDFCore"]),
        // Command-line twin: `shotpdf -o out.pdf a.png b.png`, `shotpdf --inspect out.pdf`.
        .executableTarget(name: "shotpdf", dependencies: ["ShotPDFCore"]),
        .testTarget(name: "ShotPDFCoreTests", dependencies: ["ShotPDFCore"]),
    ]
)
