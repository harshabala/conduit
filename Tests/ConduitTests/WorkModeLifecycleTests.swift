import CoreGraphics
import XCTest
@testable import Conduit

final class WorkModeLifecycleTests: XCTestCase {
    func testStoresOriginalFrameForEachTargetAndReturnsAllRestoresOnExit() {
        var lifecycle = WorkModeLifecycle()
        let conduitFrame = CGRect(x: 20, y: 30, width: 400, height: 700)
        let finderFrame = CGRect(x: 500, y: 40, width: 800, height: 860)
        let safariFrame = CGRect(x: 540, y: 50, width: 760, height: 820)

        lifecycle.begin(conduitFrame: conduitFrame)
        lifecycle.captureOriginalWindow(
            target: "com.apple.finder",
            processID: 101,
            frame: finderFrame
        )
        lifecycle.captureOriginalWindow(
            target: "com.apple.Safari",
            processID: 202,
            frame: safariFrame
        )
        XCTAssertTrue(lifecycle.commit(
            target: "com.apple.Safari",
            launchSucceeded: true,
            resizeSucceeded: true
        ))

        let exitPlan = lifecycle.exit()

        XCTAssertEqual(exitPlan.conduitFrame, conduitFrame)
        XCTAssertEqual(
            exitPlan.windows,
            [
                WorkModeWindowSnapshot(target: "com.apple.finder", processID: 101, frame: finderFrame),
                WorkModeWindowSnapshot(target: "com.apple.Safari", processID: 202, frame: safariFrame)
            ]
        )
        XCTAssertFalse(lifecycle.isActive)
    }

    func testFailedLaunchDoesNotCommitWorkModeActive() {
        var lifecycle = WorkModeLifecycle()
        lifecycle.begin(conduitFrame: CGRect(x: 0, y: 0, width: 400, height: 700))

        let committed = lifecycle.commit(
            target: "com.apple.Safari",
            launchSucceeded: false,
            resizeSucceeded: true
        )

        XCTAssertFalse(committed)
        XCTAssertFalse(lifecycle.isActive)
        XCTAssertNil(lifecycle.activeTarget)
    }

    func testExitInvalidatesPendingTransitionBeforeAsyncCommit() {
        var lifecycle = WorkModeLifecycle()
        lifecycle.begin(conduitFrame: CGRect(x: 0, y: 0, width: 400, height: 700))
        XCTAssertTrue(lifecycle.hasPendingTransition)

        _ = lifecycle.exit()

        XCTAssertFalse(lifecycle.hasPendingTransition)
        XCTAssertFalse(lifecycle.commit(
            target: "com.apple.Safari",
            launchSucceeded: true,
            resizeSucceeded: true
        ))
        XCTAssertFalse(lifecycle.isActive)
        XCTAssertNil(lifecycle.activeTarget)
    }

    func testLatestTransitionRequestReplacesEarlierRequestWhileTransitionIsPending() {
        var lifecycle = WorkModeLifecycle()
        let first = lifecycle.beginOrQueue(
            target: "com.apple.Safari",
            conduitFrame: CGRect(x: 0, y: 0, width: 400, height: 700)
        )

        guard case .started(let token) = first else {
            return XCTFail("The first request should start immediately")
        }
        XCTAssertEqual(
            lifecycle.beginOrQueue(
                target: "com.apple.TextEdit",
                conduitFrame: CGRect(x: 20, y: 20, width: 500, height: 800)
            ),
            .queued
        )
        XCTAssertEqual(
            lifecycle.beginOrQueue(
                target: "com.apple.Notes",
                conduitFrame: CGRect(x: 30, y: 30, width: 600, height: 900)
            ),
            .queued
        )
        XCTAssertEqual(lifecycle.pendingTransition, token)
        XCTAssertEqual(
            lifecycle.takeQueuedTransition(),
            WorkModeTransitionRequest(target: "com.apple.Notes")
        )
        XCTAssertNil(lifecycle.queuedTransition)
    }

    func testExitClearsQueuedTransition() {
        var lifecycle = WorkModeLifecycle()
        _ = lifecycle.beginOrQueue(target: "first", conduitFrame: nil)
        _ = lifecycle.beginOrQueue(target: "second", conduitFrame: nil)

        _ = lifecycle.exit()

        XCTAssertNil(lifecycle.queuedTransition)
    }

    func testWindowReadinessRetryPolicyUsesBoundedBackoff() {
        let policy = WorkModeWindowReadinessRetryPolicy()

        XCTAssertEqual(policy.decision(after: 0), .retry(after: 0.05))
        XCTAssertEqual(policy.decision(after: 1), .retry(after: 0.1))
        XCTAssertEqual(policy.decision(after: 2), .retry(after: 0.2))
        XCTAssertEqual(policy.decision(after: 3), .retry(after: 0.4))
        XCTAssertEqual(policy.decision(after: 4), .failed)
        XCTAssertEqual(policy.decision(after: 99), .failed)
    }

    func testFailedRestoresRemainBookkeptForRetryAndKeepLifecycleActive() {
        var lifecycle = WorkModeLifecycle()
        let conduitFrame = CGRect(x: 10, y: 10, width: 400, height: 700)
        let finder = WorkModeWindowSnapshot(
            target: "com.apple.finder",
            processID: 101,
            frame: CGRect(x: 500, y: 40, width: 800, height: 860)
        )
        let safari = WorkModeWindowSnapshot(
            target: "com.apple.Safari",
            processID: 202,
            frame: CGRect(x: 540, y: 50, width: 760, height: 820)
        )

        lifecycle.begin(conduitFrame: conduitFrame)
        lifecycle.captureOriginalWindow(
            target: finder.target,
            processID: finder.processID,
            frame: finder.frame
        )
        lifecycle.captureOriginalWindow(
            target: safari.target,
            processID: safari.processID,
            frame: safari.frame
        )
        XCTAssertTrue(lifecycle.commit(
            target: safari.target,
            launchSucceeded: true,
            resizeSucceeded: true
        ))

        let plan = lifecycle.exit()
        let result = lifecycle.finishRestore(plan: plan, failedWindows: [safari])

        XCTAssertEqual(result.restoredWindows, [finder])
        XCTAssertEqual(result.failedWindows, [safari])
        XCTAssertTrue(lifecycle.isActive)
        XCTAssertEqual(lifecycle.activeTarget, safari.target)
        XCTAssertEqual(lifecycle.conduitFrame, conduitFrame)
        XCTAssertEqual(lifecycle.originalWindow(for: safari.target), safari)

        let retryPlan = lifecycle.exit()
        let retryResult = lifecycle.finishRestore(plan: retryPlan, failedWindows: [])

        XCTAssertEqual(retryResult.restoredWindows, [safari])
        XCTAssertTrue(retryResult.failedWindows.isEmpty)
        XCTAssertFalse(lifecycle.isActive)
        XCTAssertNil(lifecycle.activeTarget)
        XCTAssertNil(lifecycle.conduitFrame)
    }

    func testRailHideInvalidatesPendingTransitionBeforeCommitOrResize() {
        let gate = WorkModeTransitionGate()
        var lifecycle = WorkModeLifecycle(transitionGate: gate)
        let rail = RailPanelLifecycle(transitionGate: gate)
        let token = lifecycle.begin(conduitFrame: nil)

        rail.hide()

        XCTAssertFalse(gate.isCurrent(token))
        XCTAssertFalse(lifecycle.commit(
            token: token,
            target: "com.apple.Safari",
            launchSucceeded: true,
            resizeSucceeded: true
        ))
        XCTAssertFalse(lifecycle.isActive)
    }

    func testRailCloseInvalidatesPendingTransitionBeforeCommitOrResize() {
        let gate = WorkModeTransitionGate()
        var lifecycle = WorkModeLifecycle(transitionGate: gate)
        let rail = RailPanelLifecycle(transitionGate: gate)
        let token = lifecycle.begin(conduitFrame: nil)

        rail.close()

        XCTAssertFalse(gate.isCurrent(token))
        XCTAssertFalse(lifecycle.commit(
            token: token,
            target: "com.apple.Safari",
            launchSucceeded: true,
            resizeSucceeded: true
        ))
        XCTAssertFalse(lifecycle.isActive)
    }

    func testExitRestoresEveryChangedTargetAfterSwitching() {
        var lifecycle = WorkModeLifecycle()
        lifecycle.begin(conduitFrame: CGRect(x: 10, y: 10, width: 400, height: 700))
        lifecycle.captureOriginalWindow(
            target: "first",
            processID: 11,
            frame: CGRect(x: 420, y: 10, width: 500, height: 700)
        )
        XCTAssertTrue(lifecycle.commit(
            target: "first",
            launchSucceeded: true,
            resizeSucceeded: true
        ))
        lifecycle.captureOriginalWindow(
            target: "second",
            processID: 22,
            frame: CGRect(x: 450, y: 20, width: 470, height: 680)
        )
        XCTAssertTrue(lifecycle.commit(
            target: "second",
            launchSucceeded: true,
            resizeSucceeded: true
        ))

        let exitPlan = lifecycle.exit()

        XCTAssertEqual(exitPlan.windows.map(\.target), ["first", "second"])
        XCTAssertNil(lifecycle.activeTarget)
    }

    func testReduceMotionDisablesAppKitFrameAnimation() {
        XCTAssertFalse(WorkModeAnimationPolicy.shouldAnimateFrameChanges(reduceMotion: true))
        XCTAssertTrue(WorkModeAnimationPolicy.shouldAnimateFrameChanges(reduceMotion: false))
    }

    func testCoordinateNormalizerRoundTripsBetweenCocoaAndAX() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let cocoaFrame = CGRect(x: 100, y: 120, width: 600, height: 500)
        let normalizer = WorkModeCoordinateNormalizer(screenFrame: screen)

        let axFrame = normalizer.axFrame(fromCocoa: cocoaFrame)

        XCTAssertEqual(axFrame, CGRect(x: 100, y: 280, width: 600, height: 500))
        XCTAssertEqual(normalizer.cocoaFrame(fromAX: axFrame), cocoaFrame)
    }
}
