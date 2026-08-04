import AppKit

/// Loads Conduit brand images from the app bundle Resources/Icons (or repo path when running unpackaged).
enum BrandAssets {
    /// Rail header mark (logical points).
    static let railMarkPoints: CGFloat = 36
    /// Onboarding hero mark.
    static let onboardingMarkPoints: CGFloat = 88
    /// Menu bar status item (Apple HIG ~18–22; we use 22 for readability of the C mark).
    static let menuBarPoints: CGFloat = 22

    /// Color app mark for rail header / Finder icon companion (not template).
    static func appMark(pointSize: CGFloat = railMarkPoints) -> NSImage? {
        // Prefer high-res masters so scaling stays crisp at larger point sizes.
        loadImage(
            names: ["AppIcon-1024", "AppMark", "AppMark@2x"],
            pointSize: pointSize,
            template: false
        )
    }

    /// Menu bar template glyph (black-on-transparent).
    static func menuBarIcon() -> NSImage? {
        // Prefer denser source (less letterboxing) scaled to 22pt for a fuller status-item presence.
        if let img = loadImage(
            names: ["MenuBarIcon22@2x", "MenuBarIcon@2x", "MenuBarIcon22", "MenuBarIcon"],
            pointSize: menuBarPoints,
            template: true
        ) {
            return img
        }
        return nil
    }

    private static func loadImage(names: [String], pointSize: CGFloat, template: Bool) -> NSImage? {
        for name in names {
            if let url = resolveURL(name: name, ext: "png"),
               let img = NSImage(contentsOf: url) {
                let sized = resize(img, pointSize: pointSize)
                sized.isTemplate = template
                sized.size = NSSize(width: pointSize, height: pointSize)
                sized.accessibilityDescription = "Conduit"
                return sized
            }
        }
        return nil
    }

    private static func resolveURL(name: String, ext: String) -> URL? {
        var candidates: [URL] = []
        // Packaged app
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("Icons/\(name).\(ext)"))
            candidates.append(res.appendingPathComponent("\(name).\(ext)"))
        }
        // SPM / dev cwd
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("Sources/Conduit/Resources/Icons/\(name).\(ext)"))
        candidates.append(cwd.appendingPathComponent("dist/Conduit.app/Contents/Resources/Icons/\(name).\(ext)"))
        if let root = ProcessInfo.processInfo.environment["CONDUIT_REPO_ROOT"] {
            candidates.append(URL(fileURLWithPath: root).appendingPathComponent("Sources/Conduit/Resources/Icons/\(name).\(ext)"))
        }
        // Executable-relative (when launched from dist)
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        candidates.append(exe.appendingPathComponent("../Resources/Icons/\(name).\(ext)"))

        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        return nil
    }

    /// Draw into a bitmap at 2× pixels for retina, with `size` in points.
    private static func resize(_ image: NSImage, pointSize: CGFloat) -> NSImage {
        let scale: CGFloat = 2
        let pixel = Int((pointSize * scale).rounded())
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixel,
            pixelsHigh: pixel,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        rep?.size = NSSize(width: pointSize, height: pointSize)
        guard let rep else {
            let size = NSSize(width: pointSize, height: pointSize)
            let out = NSImage(size: size)
            out.lockFocus()
            NSGraphicsContext.current?.imageInterpolation = .high
            image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
            out.unlockFocus()
            return out
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(
            in: NSRect(x: 0, y: 0, width: pointSize, height: pointSize),
            from: NSRect(origin: .zero, size: image.size),
            operation: .sourceOver,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()

        let out = NSImage(size: NSSize(width: pointSize, height: pointSize))
        out.addRepresentation(rep)
        return out
    }
}
