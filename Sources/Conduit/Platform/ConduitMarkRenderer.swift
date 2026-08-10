import AppKit
import ConduitCore
import CoreGraphics

enum ConduitMarkRenderer {
    static func image(
        state: AgentPresenceState,
        phase: CGFloat,
        size: CGFloat,
        scale: CGFloat,
        appearance: NSAppearance?,
        template: Bool
    ) -> NSImage {
        let pointSize = max(size, 1)
        let pixelSize = max(Int((pointSize * max(scale, 1)).rounded()), 1)
        let image = NSImage(size: NSSize(width: pointSize, height: pointSize))
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            return image
        }

        bitmap.size = NSSize(width: pointSize, height: pointSize)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let cg = context.cgContext
        cg.clear(CGRect(x: 0, y: 0, width: pointSize, height: pointSize))

        let geometry = ConduitMarkGeometry(
            size: pointSize,
            inset: pointSize * 0.16
        )
        let draw = {
            drawArc(in: cg, geometry: geometry, state: state, size: pointSize, template: template)
            drawStateDetails(
                in: cg,
                geometry: geometry,
                state: state,
                phase: normalizedPhase(phase),
                size: pointSize,
                template: template
            )
        }
        if let appearance {
            appearance.performAsCurrentDrawingAppearance(draw)
        } else {
            draw()
        }

        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        image.addRepresentation(bitmap)
        image.isTemplate = template
        image.size = NSSize(width: pointSize, height: pointSize)
        image.accessibilityDescription = "Conduit"
        return image
    }

    private static func normalizedPhase(_ phase: CGFloat) -> CGFloat {
        let value = phase.truncatingRemainder(dividingBy: 1)
        return value >= 0 ? value : value + 1
    }

    private static func drawArc(
        in context: CGContext,
        geometry: ConduitMarkGeometry,
        state: AgentPresenceState,
        size: CGFloat,
        template: Bool
    ) {
        let center = CGPoint(x: geometry.arcBounds.midX, y: geometry.arcBounds.midY)
        let radius = geometry.arcBounds.width / 2
        let path = CGMutablePath()
        path.addArc(
            center: center,
            radius: radius,
            startAngle: geometry.startAngle,
            endAngle: geometry.endAngle,
            clockwise: false
        )

        context.saveGState()
        context.addPath(path)
        context.setLineWidth(max(size * 0.15, 2))
        context.setLineCap(.round)
        context.replacePathWithStrokedPath()
        context.clip()

        let colors = arcColors(for: state, template: template)
        let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: colors as CFArray,
            locations: [0, 1]
        )
        if let gradient {
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: size),
                end: CGPoint(x: size, y: 0),
                options: []
            )
        } else {
            context.setFillColor(colors[0])
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        }
        context.restoreGState()
    }

    private static func drawStateDetails(
        in context: CGContext,
        geometry: ConduitMarkGeometry,
        state: AgentPresenceState,
        phase: CGFloat,
        size: CGFloat,
        template: Bool
    ) {
        let center = CGPoint(x: geometry.dotFrame.midX, y: geometry.dotFrame.midY)
        let dotDiameter = geometry.dotFrame.width
        let baseColor = dotColor(for: state, template: template)
        let motion = CGFloat(sin(Double(phase) * Double.pi * 2))

        switch state {
        case .thinking:
            let spacing = dotDiameter * 1.2
            for index in 0..<3 {
                let pulse = CGFloat(
                    max(0.25, (sin(Double(phase) * Double.pi * 2 - Double(index) * 1.7) + 1) / 2)
                )
                let diameter = dotDiameter * (0.55 + (pulse * 0.35))
                let dot = CGRect(
                    x: center.x - (diameter / 2) + ((CGFloat(index) - 1) * spacing),
                    y: center.y - (diameter / 2),
                    width: diameter,
                    height: diameter
                )
                fillCircle(in: context, rect: dot, color: baseColor, alpha: pulse)
            }
        case .responding:
            for ringIndex in 0..<2 {
                let progress = normalizedPhase(phase + (CGFloat(ringIndex) * 0.5))
                let radius = dotDiameter * (1.7 + (progress * 4.5))
                let ringRect = CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
                context.saveGState()
                context.setStrokeColor(baseColor.copy(alpha: (1 - progress) * 0.45) ?? baseColor)
                context.setLineWidth(max(size * 0.035, 0.8))
                context.strokeEllipse(in: ringRect)
                context.restoreGState()
            }
            fillCircle(in: context, rect: geometry.dotFrame, color: baseColor, alpha: 0.98)
        case .active:
            let scale = 1 + (motion * 0.06)
            fillCircle(in: context, rect: scaled(geometry.dotFrame, around: center, by: scale), color: baseColor, alpha: 0.98)
        case .default:
            let scale = 1 + (motion * 0.035)
            fillCircle(in: context, rect: scaled(geometry.dotFrame, around: center, by: scale), color: baseColor, alpha: 0.95)
        case .offline:
            fillCircle(in: context, rect: geometry.dotFrame, color: baseColor, alpha: 0.75)
        }
    }

    private static func scaled(_ rect: CGRect, around center: CGPoint, by scale: CGFloat) -> CGRect {
        let width = rect.width * scale
        let height = rect.height * scale
        return CGRect(
            x: center.x - (width / 2),
            y: center.y - (height / 2),
            width: width,
            height: height
        )
    }

    private static func fillCircle(in context: CGContext, rect: CGRect, color: CGColor, alpha: CGFloat) {
        context.saveGState()
        context.setFillColor(color.copy(alpha: alpha) ?? color)
        context.fillEllipse(in: rect)
        context.restoreGState()
    }

    private static func arcColors(for state: AgentPresenceState, template: Bool) -> [CGColor] {
        if template {
            let color = NSColor.labelColor.cgColor
            return [color, color]
        }
        if state == .offline {
            let gray = NSColor(srgbRed: 0.62, green: 0.63, blue: 0.65, alpha: 1).cgColor
            return [gray, gray]
        }
        return [
            NSColor(srgbRed: 0.21, green: 0.55, blue: 1.0, alpha: 1).cgColor,
            NSColor(srgbRed: 1.0, green: 0.74, blue: 0.42, alpha: 1).cgColor
        ]
    }

    private static func dotColor(for state: AgentPresenceState, template: Bool) -> CGColor {
        if template { return NSColor.labelColor.cgColor }
        if state == .offline {
            return NSColor(srgbRed: 0.58, green: 0.59, blue: 0.61, alpha: 1).cgColor
        }
        return NSColor(srgbRed: 1.0, green: 0.82, blue: 0.53, alpha: 1).cgColor
    }
}
