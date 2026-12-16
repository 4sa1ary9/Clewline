// 改编自 Caby 的 macOS 图标生成脚本。
import AppKit
import ImageIO

do {
    guard CommandLine.arguments.count == 2 else {
        throw CocoaError(.fileWriteInvalidFileName)
    }
    let output = URL(fileURLWithPath: CommandLine.arguments[1])
    let side: CGFloat = 1024
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
        let tile = NSBezierPath(roundedRect: NSRect(x: 104, y: 104, width: 816, height: 816), xRadius: 188, yRadius: 188)
        NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.67, blue: 0.72, alpha: 1),
                   ending: NSColor(srgbRed: 0.07, green: 0.29, blue: 0.56, alpha: 1))?.draw(in: tile, angle: -68)
        let line = NSBezierPath()
        line.lineWidth = 58
        line.lineCapStyle = .round
        line.move(to: CGPoint(x: 736, y: 330))
        line.curve(to: CGPoint(x: 298, y: 460), controlPoint1: CGPoint(x: 502, y: 258), controlPoint2: CGPoint(x: 298, y: 285))
        line.curve(to: CGPoint(x: 718, y: 580), controlPoint1: CGPoint(x: 298, y: 770), controlPoint2: CGPoint(x: 718, y: 822))
        line.curve(to: CGPoint(x: 406, y: 362), controlPoint1: CGPoint(x: 718, y: 461), controlPoint2: CGPoint(x: 497, y: 398))
        NSColor.white.setStroke()
        line.stroke()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: CGRect(x: 456, y: 496, width: 94, height: 94)).fill()
        return true
    }
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let source = bitmap.cgImage,
          let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let data = CFDataCreateMutable(nil, 0),
          let destination = CGImageDestinationCreateWithData(data, "com.apple.icns" as CFString, 10, nil)
    else { throw CocoaError(.fileWriteUnknown) }

    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = size * scale
            guard let context = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { throw CocoaError(.fileWriteUnknown) }
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
            guard let representation = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
            let dpi = 72 * scale
            CGImageDestinationAddImage(destination, representation, [
                kCGImagePropertyDPIWidth: dpi,
                kCGImagePropertyDPIHeight: dpi,
            ] as CFDictionary)
        }
    }
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    try (data as Data).write(to: output)
} catch {
    FileHandle.standardError.write(Data("无法生成 Clewline 图标：\(error.localizedDescription)\n".utf8))
    exit(1)
}
