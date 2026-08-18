import XCTest
@testable import Conduit

final class ActionExecutorTests: XCTestCase {
    func testCapturedTargetValidityRejectsMissingOrReusedProcess() {
        let target = FocusedAppTarget(
            context: FocusedAppContext(
                bundleID: "com.apple.TextEdit",
                appName: "TextEdit",
                windowTitle: "Notes",
                secureFieldActive: false,
                isExcluded: false,
                axTrusted: true,
                updatedAt: Date(),
                processID: 42
            ),
            processID: 42
        )

        XCTAssertTrue(ActionExecutor.isValidCapturedTarget(
            target,
            runningBundleID: "com.apple.TextEdit",
            isTerminated: false
        ))
        XCTAssertFalse(ActionExecutor.isValidCapturedTarget(
            target,
            runningBundleID: nil,
            isTerminated: true
        ))
        XCTAssertFalse(ActionExecutor.isValidCapturedTarget(
            target,
            runningBundleID: "com.apple.Notes",
            isTerminated: false
        ))
    }

    func testCapturedTargetValidityRejectsMismatchedCapturedProcessID() {
        let target = FocusedAppTarget(
            context: FocusedAppContext(
                bundleID: "com.apple.TextEdit",
                appName: "TextEdit",
                windowTitle: "Notes",
                secureFieldActive: false,
                isExcluded: false,
                axTrusted: true,
                updatedAt: Date(),
                processID: 42
            ),
            processID: 43
        )

        XCTAssertFalse(ActionExecutor.isValidCapturedTarget(
            target,
            runningBundleID: "com.apple.TextEdit",
            isTerminated: false
        ))
    }
}
