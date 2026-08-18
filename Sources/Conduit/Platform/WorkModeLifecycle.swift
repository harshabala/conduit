import CoreGraphics
import Foundation

struct WorkModeWindowSnapshot: Equatable {
    let target: String
    let processID: Int32
    /// Snapshots are always stored in Cocoa coordinates.
    let frame: CGRect
}

struct WorkModeRestorePlan: Equatable {
    let conduitFrame: CGRect?
    let windows: [WorkModeWindowSnapshot]
}

/// AppKit-independent state for Work Mode's all-or-nothing lifecycle.
struct WorkModeLifecycle {
    private(set) var conduitFrame: CGRect?
    private(set) var originalWindows: [String: WorkModeWindowSnapshot] = [:]
    private(set) var activeTarget: String?
    private(set) var hasPendingTransition = false

    var isActive: Bool { activeTarget != nil }

    mutating func begin(conduitFrame: CGRect?) {
        hasPendingTransition = true
        if self.conduitFrame == nil {
            self.conduitFrame = conduitFrame
        }
    }

    mutating func captureOriginalWindow(target: String, processID: Int32, frame: CGRect) {
        guard originalWindows[target] == nil else { return }
        originalWindows[target] = WorkModeWindowSnapshot(
            target: target,
            processID: processID,
            frame: frame
        )
    }

    func originalWindow(for target: String) -> WorkModeWindowSnapshot? {
        originalWindows[target]
    }

    @discardableResult
    mutating func commit(
        target: String,
        launchSucceeded: Bool,
        resizeSucceeded: Bool
    ) -> Bool {
        guard hasPendingTransition, launchSucceeded && resizeSucceeded else {
            hasPendingTransition = false
            activeTarget = nil
            return false
        }
        hasPendingTransition = false
        activeTarget = target
        return true
    }

    mutating func exit() -> WorkModeRestorePlan {
        hasPendingTransition = false
        let plan = WorkModeRestorePlan(
            conduitFrame: conduitFrame,
            windows: originalWindows.values.sorted { $0.target < $1.target }
        )
        conduitFrame = nil
        originalWindows.removeAll()
        activeTarget = nil
        return plan
    }
}

struct WorkModeCoordinateNormalizer: Equatable {
    let screenFrame: CGRect

    /// Converts the AX top-left origin used at the accessibility boundary to
    /// the Cocoa bottom-left origin used by NSWindow and all stored snapshots.
    func cocoaFrame(fromAX frame: CGRect) -> CGRect {
        CGRect(
            x: frame.minX,
            y: screenFrame.maxY - frame.maxY,
            width: frame.width,
            height: frame.height
        )
    }

    /// Converts the Cocoa frame used internally to the AX representation.
    func axFrame(fromCocoa frame: CGRect) -> CGRect {
        CGRect(
            x: frame.minX,
            y: screenFrame.maxY - frame.maxY,
            width: frame.width,
            height: frame.height
        )
    }
}

enum WorkModeAnimationPolicy {
    static func shouldAnimateFrameChanges(reduceMotion: Bool) -> Bool {
        !reduceMotion
    }
}
