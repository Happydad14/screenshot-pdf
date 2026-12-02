import CoreGraphics
import Foundation
import Vision

/// One line of text found in an image.
public struct RecognizedLine: Equatable {
    public let text: String
    /// Normalised to 0...1 with the origin at the bottom-left (Vision's
    /// convention, and also PDF's, so it maps straight onto a page).
    public let box: CGRect

    public init(text: String, box: CGRect) {
        self.text = text
        self.box = box
    }
}

public enum TextRecognition {
    /// On-device OCR with Apple's Vision framework. Nothing leaves the Mac.
    public static func recognize(_ image: CGImage) -> [RecognizedLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        // Screenshot text is small relative to the image; let Vision look for
        // lines down to about 8 pixels high instead of its default cut-off.
        request.minimumTextHeight = Float(min(0.03125, 8.0 / Double(max(image.height, 1))))

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        let observations: [VNRecognizedTextObservation] = request.results ?? []
        return observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : RecognizedLine(text: text, box: observation.boundingBox)
        }
    }

    /// Lines as plain text, top to bottom. Pieces that sit on the same row
    /// (table cells, a label and its value) are joined left to right with
    /// " | ", which keeps tables readable for Claude or Codex.
    public static func readingOrder(_ lines: [RecognizedLine]) -> String {
        let sorted = lines.sorted { $0.box.midY > $1.box.midY }
        var rows: [[RecognizedLine]] = []
        for line in sorted {
            if let anchor = rows.last?.first,
               abs(anchor.box.midY - line.box.midY) < min(anchor.box.height, line.box.height) * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows
            .map { row in row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " | ") }
            .joined(separator: "\n")
    }
}
