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

        _ = lifecycle.exit()

        XCTAssertFalse(lifecycle.commit(
            target: "com.apple.Safari",
            launchSucceeded: true,
            resizeSucceeded: true
        ))
        XCTAssertFalse(lifecycle.isActive)
        XCTAssertNil(lifecycle.activeTarget)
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
