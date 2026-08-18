import CoreGraphics
import Foundation

struct WorkModeWindowSnapshot: Equatable {
    let target: String
    let processID: Int32
    /// Snapshots are always stored in Cocoa coordinates.
    let frame: CGRect
}

struct WorkModeTransitionToken: Equatable {
    fileprivate let generation: UInt64
}

struct WorkModeTransitionRequest: Equatable {
    let target: String
}

enum WorkModeTransitionDecision: Equatable {
    case started(WorkModeTransitionToken)
    case queued
}

enum WorkModeWindowReadinessRetryDecision: Equatable {
    case retry(after: TimeInterval)
    case failed
}

/// Bounds the short period in which a launched app can expose its first AX window.
struct WorkModeWindowReadinessRetryPolicy: Equatable {
    private let delays: [TimeInterval] = [0.05, 0.1, 0.2, 0.4]

    func decision(after retryCount: Int) -> WorkModeWindowReadinessRetryDecision {
        guard retryCount >= 0, retryCount < delays.count else { return .failed }
        return .retry(after: delays[retryCount])
    }
}

/// AppKit-independent invalidation boundary shared by Work Mode and the rail.
final class WorkModeTransitionGate {
    private var generation: UInt64 = 0

    func begin() -> WorkModeTransitionToken {
        generation &+= 1
        return WorkModeTransitionToken(generation: generation)
    }

    func invalidate() {
        generation &+= 1
    }

    func isCurrent(_ token: WorkModeTransitionToken) -> Bool {
        token.generation == generation
    }
}

/// Pure lifecycle hook used by rail hide and close paths before AppKit work.
struct RailPanelLifecycle {
    private let transitionGate: WorkModeTransitionGate

    init(transitionGate: WorkModeTransitionGate) {
        self.transitionGate = transitionGate
    }

    func hide() {
        transitionGate.invalidate()
    }

    func close() {
        hide()
    }
}

struct WorkModeRestorePlan: Equatable {
    let conduitFrame: CGRect?
    let windows: [WorkModeWindowSnapshot]
    let activeTarget: String?

    init(
        conduitFrame: CGRect?,
        windows: [WorkModeWindowSnapshot],
        activeTarget: String? = nil
    ) {
        self.conduitFrame = conduitFrame
        self.windows = windows
        self.activeTarget = activeTarget
    }
}

struct WorkModeRestoreResult: Equatable {
    let restoredWindows: [WorkModeWindowSnapshot]
    let failedWindows: [WorkModeWindowSnapshot]

    var hasFailures: Bool { !failedWindows.isEmpty }
}

/// AppKit-independent state for Work Mode's all-or-nothing lifecycle.
///
/// This is value state with one intentionally shared reference: the gate is
/// also owned by RailPanelLifecycle so rail hide/close can invalidate an
/// in-flight transition. Keep the lifecycle owned by one WorkModeController;
/// copying it would copy the state while retaining the shared gate.
struct WorkModeLifecycle {
    private(set) var conduitFrame: CGRect?
    private(set) var originalWindows: [String: WorkModeWindowSnapshot] = [:]
    private(set) var activeTarget: String?
    private(set) var pendingTransition: WorkModeTransitionToken?
    private(set) var queuedTransition: WorkModeTransitionRequest?
    let transitionGate: WorkModeTransitionGate

    init(transitionGate: WorkModeTransitionGate = WorkModeTransitionGate()) {
        self.transitionGate = transitionGate
    }

    var isActive: Bool { activeTarget != nil }
    var hasPendingTransition: Bool { pendingTransition != nil }

    func canCommit(_ token: WorkModeTransitionToken) -> Bool {
        pendingTransition == token && transitionGate.isCurrent(token)
    }

    mutating func beginOrQueue(
        target: String,
        conduitFrame: CGRect?
    ) -> WorkModeTransitionDecision {
        guard pendingTransition == nil else {
            queuedTransition = WorkModeTransitionRequest(target: target)
            return .queued
        }
        return .started(begin(conduitFrame: conduitFrame))
    }

    mutating func takeQueuedTransition() -> WorkModeTransitionRequest? {
        defer { queuedTransition = nil }
        return queuedTransition
    }

    @discardableResult
    mutating func begin(conduitFrame: CGRect?) -> WorkModeTransitionToken {
        let token = transitionGate.begin()
        pendingTransition = token
        if self.conduitFrame == nil {
            self.conduitFrame = conduitFrame
        }
        return token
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
        token: WorkModeTransitionToken,
        target: String,
        launchSucceeded: Bool,
        resizeSucceeded: Bool
    ) -> Bool {
        guard canCommit(token) else {
            return false
        }
        guard launchSucceeded && resizeSucceeded else {
            pendingTransition = nil
            activeTarget = nil
            return false
        }
        pendingTransition = nil
        activeTarget = target
        return true
    }

    @discardableResult
    mutating func commit(
        target: String,
        launchSucceeded: Bool,
        resizeSucceeded: Bool
    ) -> Bool {
        guard let token = pendingTransition else { return false }
        return commit(
            token: token,
            target: target,
            launchSucceeded: launchSucceeded,
            resizeSucceeded: resizeSucceeded
        )
    }

    mutating func exit() -> WorkModeRestorePlan {
        transitionGate.invalidate()
        let plan = WorkModeRestorePlan(
            conduitFrame: conduitFrame,
            windows: originalWindows.values.sorted { $0.target < $1.target },
            activeTarget: activeTarget
        )
        pendingTransition = nil
        queuedTransition = nil
        conduitFrame = nil
        originalWindows.removeAll()
        activeTarget = nil
        return plan
    }

    mutating func finishRestore(
        plan: WorkModeRestorePlan,
        failedWindows: [WorkModeWindowSnapshot]
    ) -> WorkModeRestoreResult {
        let failedTargets = Set(failedWindows.map(\.target))
        let failed = plan.windows.filter { failedTargets.contains($0.target) }
        let restored = plan.windows.filter { !failedTargets.contains($0.target) }

        guard !failed.isEmpty else {
            return WorkModeRestoreResult(
                restoredWindows: restored,
                failedWindows: []
            )
        }

        originalWindows = Dictionary(uniqueKeysWithValues: failed.map { ($0.target, $0) })
        conduitFrame = plan.conduitFrame
        activeTarget = plan.activeTarget ?? failed.first?.target
        return WorkModeRestoreResult(
            restoredWindows: restored,
            failedWindows: failed
        )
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
