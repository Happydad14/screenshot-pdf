import CoreGraphics

/// When a screenshot is very tall (a scrolling capture of a web page or a long
/// list), one PDF page would be shrunk until its text is unreadable: a model
/// looks at each page as one picture of limited size. Splitting it into
/// page-shaped slices, with a little overlap so no line is cut in half on both
/// sides, keeps the text legible.
public struct SplitOptions: Equatable {
    public var enabled: Bool = true
    /// Split only images taller than `tallRatio` × their width. 2.5 leaves
    /// iPhone screenshots (about 2.17) and ordinary Mac screenshots whole.
    public var tallRatio: Double = 2.5
    /// Each slice is `pageRatio` × the width tall (1.4 ≈ a portrait page).
    public var pageRatio: Double = 1.4
    /// Overlap between neighbouring slices, as a share of the slice height.
    public var overlap: Double = 0.04

    public init(enabled: Bool = true) {
        self.enabled = enabled
    }
}

public enum PageSplitter {
    /// Slices in pixel coordinates with the origin at the top-left, which is
    /// what `CGImage.cropping(to:)` expects. Always returns at least one rect.
    public static func slices(width: Int, height: Int, options: SplitOptions) -> [CGRect] {
        let whole = [CGRect(x: 0, y: 0, width: width, height: height)]
        guard options.enabled, width > 0, height > 0,
              Double(height) > Double(width) * options.tallRatio
        else { return whole }

        let sliceHeight = max(1, Int((Double(width) * options.pageRatio).rounded()))
        let overlap = Int(Double(sliceHeight) * options.overlap)
        let step = max(1, sliceHeight - overlap)

        var rects: [CGRect] = []
        var top = 0
        while true {
            let h = min(sliceHeight, height - top)
            rects.append(CGRect(x: 0, y: top, width: width, height: h))
            if top + h >= height { break }
            top += step
        }

        // Fold a thin last slice into the one before it rather than spending a
        // page on a sliver.
        if rects.count > 1, let last = rects.last, last.height < CGFloat(sliceHeight) * 0.3 {
            rects.removeLast()
            let previous = rects.removeLast()
            rects.append(CGRect(x: 0, y: previous.minY, width: CGFloat(width), height: CGFloat(height) - previous.minY))
        }
        return rects
    }

    public static func pageCount(width: Int, height: Int, options: SplitOptions) -> Int {
        slices(width: width, height: height, options: options).count
    }
}
