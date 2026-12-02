// Writes a PNG with black text on white, for the smoke test.
//   swift scripts/make-fixture.swift OUT.png WIDTH HEIGHT "top line" ["bottom line"]
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 5, let width = Int(args[2]), let height = Int(args[3]) else {
    FileHandle.standardError.write("usage: make-fixture.swift OUT.png WIDTH HEIGHT TOP [BOTTOM]\n".data(using: .utf8)!)
    exit(2)
}

let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: width, height: height))
let font = CTFontCreateWithName("Helvetica" as CFString, 44, nil)
let attributes: [NSAttributedString.Key: Any] = [
    NSAttributedString.Key(kCTFontAttributeName as String): font,
    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
]
func draw(_ text: String, y: CGFloat) {
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes) as CFAttributedString)
    context.textPosition = CGPoint(x: 50, y: y)
    CTLineDraw(line, context)
}
draw(args[4], y: CGFloat(height) - 90)
if args.count > 5 { draw(args[5], y: 60) }

let url = URL(fileURLWithPath: args[1]) as CFURL
let destination = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
guard CGImageDestinationFinalize(destination) else { exit(1) }
