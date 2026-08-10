import XCTest
import ConduitCore

final class MemorySnapshotRendererTests: XCTestCase {
    func testRenderingIsDeterministicAndKeepsSectionOrder() throws {
        let snapshot = MemorySnapshot(
            draft: draft(
                objectiveTitle: "Ship the first version",
                desiredOutcome: "A readable handoff",
                status: "active",
                steps: [
                    MemoryPlanStep(description: "Draft the handoff", status: "done"),
                    MemoryPlanStep(description: "Review with user", status: "pending")
                ],
                outcome: "Still in progress",
                apps: ["Safari", "Mail", "safari"]
            ),
            saveID: "mem_a1",
            createdAt: Date(timeIntervalSince1970: 1_754_563_200)
        )
        let renderer = MemorySnapshotRenderer()

        let first = try renderer.render(snapshot)
        let second = try renderer.render(snapshot)

        XCTAssertEqual(first, second)
        XCTAssertTrue(first.hasPrefix("---\nsource: \"conduit\""))
        XCTAssertLessThan(first.range(of: "## Desired outcome")!.lowerBound, first.range(of: "## Status")!.lowerBound)
        XCTAssertLessThan(first.range(of: "## Status")!.lowerBound, first.range(of: "## Plan")!.lowerBound)
        XCTAssertLessThan(first.range(of: "## Plan")!.lowerBound, first.range(of: "## Session outcome")!.lowerBound)
        XCTAssertLessThan(first.range(of: "## Session outcome")!.lowerBound, first.range(of: "## Apps used")!.lowerBound)
        XCTAssertEqual(first.components(separatedBy: "- Safari").count - 1, 1)
    }

    func testRendererEscapesStructuredTextAndRedactsCredentialLikeValues() throws {
        let snapshot = MemorySnapshot(
            draft: draft(
                objectiveTitle: "# Unsafe\nheading",
                desiredOutcome: "---\napi_key=sk-1234567890",
                status: "active",
                steps: [MemoryPlanStep(description: "`raw`\n- injected", status: "blocked")],
                outcome: "Window title and secure field must not be exported",
                apps: []
            ),
            saveID: "mem_escape",
            createdAt: Date(timeIntervalSince1970: 1_754_563_200)
        )

        let document = try MemorySnapshotRenderer().render(snapshot)

        XCTAssertTrue(document.contains("# \\# Unsafe heading"))
        XCTAssertTrue(document.contains("_No apps recorded._"))
        XCTAssertTrue(document.contains("(blocked)"))
        XCTAssertFalse(document.contains("sk-1234567890"))
        XCTAssertFalse(document.contains("api_key="))
        XCTAssertFalse(document.contains("window title"))
    }

    func testRendererUsesExplicitEmptyMarkers() throws {
        let snapshot = MemorySnapshot(
            draft: draft(
                objectiveTitle: "",
                desiredOutcome: "",
                status: "",
                steps: [],
                outcome: "",
                apps: []
            ),
            saveID: "mem_empty",
            createdAt: Date(timeIntervalSince1970: 1_754_563_200)
        )

        let document = try MemorySnapshotRenderer().render(snapshot)

        XCTAssertTrue(document.contains("# Untitled objective"))
        XCTAssertTrue(document.contains("_Not set._"))
        XCTAssertTrue(document.contains("_No plan steps._"))
        XCTAssertTrue(document.contains("_Not yet ended._"))
        XCTAssertTrue(document.contains("_No apps recorded._"))
    }

    private func draft(
        objectiveTitle: String,
        desiredOutcome: String,
        status: String,
        steps: [MemoryPlanStep],
        outcome: String,
        apps: [String]
    ) -> MemorySnapshotDraft {
        MemorySnapshotDraft(
            sessionID: "ses_test",
            objectiveID: "obj_test",
            startedAt: Date(timeIntervalSince1970: 1_754_559_600),
            endedAt: nil,
            objectiveTitle: objectiveTitle,
            desiredOutcome: desiredOutcome,
            objectiveStatus: status,
            planSteps: steps,
            sessionOutcome: outcome,
            appNames: apps
        )
    }
}
