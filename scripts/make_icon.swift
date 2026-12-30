// Draws the app icon. mkdir -p build/AppIcon.iconset && swift scripts/make_icon.swift && iconutil -c icns build/AppIcon.iconset -o app/AppIcon.icns
import AppKit
import CoreGraphics

let colors = [
    CGColor(red: 0.04, green: 0.80, blue: 0.91, alpha: 1), CGColor(red: 0.08, green: 0.36, blue: 0.96, alpha: 1),
    CGColor(red: 0.15, green: 0.08, blue: 0.59, alpha: 1),
]
for point in [16, 32, 128, 256, 512] {
    for multiple in [1, 2] {
        let size = point * multiple
        let side = CGFloat(size)
        let scale = side / 1024
        let ctx = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        let square = CGPath(roundedRect: CGRect(x: 91, y: 91, width: 842, height: 842), cornerWidth: 192, cornerHeight: 192, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 32, color: CGColor(gray: 0, alpha: 0.26))
        ctx.addPath(square)
        ctx.setFillColor(colors.last!)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(square)
        ctx.clip()
        ctx.drawLinearGradient(
            CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.57, 1])!, start: CGPoint(x: 300, y: 970),
            end: CGPoint(x: 690, y: 55), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        let heights: [CGFloat] = [115, 245, 170, 426, 302, 146, 231]
        for (i, h) in heights.enumerated() {
            ctx.setFillColor(CGColor(gray: 1, alpha: i == 0 || i == 6 ? 0.82 : 1))
            ctx.addPath(
                CGPath(roundedRect: CGRect(x: CGFloat(i * 85 + 227), y: 560 - h / 2, width: 60, height: h), cornerWidth: 30, cornerHeight: 30, transform: nil))
            ctx.fillPath()
        }
        ctx.setFillColor(CGColor(red: 0.45, green: 0.98, blue: 0.94, alpha: 1))
        for (x, w) in [(230, 325), (590, 180)] {
            ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: 230, width: w, height: 48), cornerWidth: 24, cornerHeight: 24, transform: nil))
            ctx.fillPath()
        }
        let data = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
        try data.write(to: URL(fileURLWithPath: "build/AppIcon.iconset/icon_\(point)x\(point)" + (multiple == 2 ? "@2x" : "") + ".png"))
    }
}
