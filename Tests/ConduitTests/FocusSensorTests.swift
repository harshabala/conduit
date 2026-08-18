import Foundation
import XCTest
@testable import Conduit

final class FocusSensorTests: XCTestCase {
    func testExcludingRetainedContextWhileConduitIsFrontmostClearsContextAndTarget() {
        let context = FocusedAppContext(
            bundleID: "com.example.Editor",
            appName: "Editor",
            windowTitle: "Draft",
            secureFieldActive: false,
            isExcluded: false,
            axTrusted: true,
            updatedAt: Date(),
            processID: 42
        )
        let target = FocusedAppTarget(context: context, processID: 42)

        let retainedState = FocusSensor.retainedStateAfterExclusionChange(
            context: context,
            capturedTarget: target,
            excludedBundleIDs: [context.bundleID],
            isConduitFrontmost: true
        )

        XCTAssertEqual(retainedState.context, .empty)
        XCTAssertNil(retainedState.capturedTarget)
    }

    func testNonExcludedRetainedContextSurvivesWhileConduitIsFrontmost() {
        let context = FocusedAppContext(
            bundleID: "com.example.Editor",
            appName: "Editor",
            windowTitle: "Draft",
            secureFieldActive: false,
            isExcluded: false,
            axTrusted: true,
            updatedAt: Date(),
            processID: 42
        )

        let retainedState = FocusSensor.retainedStateAfterExclusionChange(
            context: context,
            capturedTarget: FocusedAppTarget(context: context, processID: 42),
            excludedBundleIDs: [],
            isConduitFrontmost: true
        )

        XCTAssertEqual(retainedState.context, context)
        XCTAssertEqual(retainedState.capturedTarget?.context, context)
    }
}
