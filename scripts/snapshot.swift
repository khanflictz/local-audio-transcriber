import AppKit
import SwiftUI

// Draws the app's real views into PNG files from a practice library. No window is shown and the screen is never captured.
@main struct Snapshot {
    static func draw<V: View>(_ view: V, _ size: NSSize, _ file: URL) throws {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        for _ in 0..<15 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        image.size = size
        host.cacheDisplay(in: host.bounds, to: image)
        try image.representation(using: .png, properties: [:])!.write(to: file)
    }
    @MainActor static func main() throws {
        Options.data = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let out = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let studio = Studio.shared
        try draw(MainView(), NSSize(width: 1180, height: 760), out.appendingPathComponent("main.png"))
        studio.timestamps = true
        studio.current = studio.history.last
        try draw(MainView(), NSSize(width: 1180, height: 760), out.appendingPathComponent("timestamps.png"))
        try draw(ExportSheet(s: studio), NSSize(width: 475, height: 330), out.appendingPathComponent("export.png"))
    }
}
