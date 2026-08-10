import CoreGraphics
import Foundation

public struct ConduitMarkGeometry: Equatable, Sendable {
    public let arcBounds: CGRect
    public let dotFrame: CGRect
    public let startAngle: CGFloat
    public let endAngle: CGFloat

    public init(size: CGFloat, inset: CGFloat) {
        let safeSize = max(size, 0)
        let safeInset = min(max(inset, 0), safeSize / 2)
        let diameter = max(safeSize - (safeInset * 2), 0)
        let dotDiameter = max(diameter * 0.18, 2)
        let center = CGPoint(x: safeSize / 2, y: safeSize / 2)

        self.arcBounds = CGRect(
            x: safeInset,
            y: safeInset,
            width: diameter,
            height: diameter
        )
        self.dotFrame = CGRect(
            x: center.x - (dotDiameter / 2),
            y: center.y - (dotDiameter / 2),
            width: dotDiameter,
            height: dotDiameter
        )
        self.startAngle = CGFloat.pi * 0.23
        self.endAngle = CGFloat.pi * 1.77
    }
}

public enum ConduitMarkMotionPolicy {
    public static func animates(
        state: AgentPresenceState,
        reduceMotion: Bool
    ) -> Bool {
        guard !reduceMotion else { return false }
        switch state {
        case .default, .active, .thinking, .responding:
            return true
        case .offline:
            return false
        }
    }

    public static func animates(
        state: AgentPresenceState,
        phase: AgentActivityPhase?,
        reduceMotion: Bool
    ) -> Bool {
        guard phase != .blocked, phase != .failed else { return false }
        return animates(state: state, reduceMotion: reduceMotion)
    }
}
