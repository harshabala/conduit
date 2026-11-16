import Foundation
@testable import Conduit
import Testing

@Suite struct ActionPolicyTests {
    @Test(arguments: [
        (RiskClass.r0Observe, ActionRunStatus.approved),
        (.r1Prepare, .approved),
        (.r2Reversible, .awaitingApproval),
        (.r3External, .awaitingApproval),
        (.r4High, .blocked)
    ])
    func proposeStatusFollowsRiskTier(risk: RiskClass, expected: ActionRunStatus) {
        let action = ConduitAction.propose(
            kind: .copyToClipboard, title: "t", detail: "d", payload: .text("x"),
            risk: risk, objectiveID: nil, planStepID: nil, sessionID: "s", fingerprint: "fp"
        )
        #expect(action.status == expected)
        #expect(action.risk == risk)
        // Only auto-approved actions carry a decision time; blocked ones explain why.
        #expect((action.decidedAt != nil) == (expected == .approved))
        #expect((action.errorMessage == "Blocked by policy") == (expected == .blocked))
    }

    @Test func externalSurfacesDefaultToApproval() {
        #expect(ActionKind.prepareMailto.defaultRisk == .r3External)
        #expect(ActionKind.computerUseConsent.defaultRisk == .r3External)
        for kind in ActionKind.allCases {
            #expect(kind.defaultRisk != .r4High, "allowlisted kinds are never hard-blocked by default")
        }
    }

    /// Same table the sidecar goal engine is tested against (docs/contracts/risk-gate.json).
    @Test func policyMatchesSharedRiskGateTable() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/contracts/risk-gate.json")
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let tiers = try #require(json["tiers"] as? [String: [String: Bool]])
        #expect(Set(tiers.keys) == Set(RiskClass.allCases.map(\.rawValue)))
        for risk in RiskClass.allCases {
            let rule = try #require(tiers[risk.rawValue])
            #expect(ActionPolicy.requiresImmediateApproval(risk) == rule["requires_approval"], "\(risk)")
            #expect(ActionPolicy.isHardBlocked(risk) == rule["blocked"], "\(risk)")
        }
    }

    @Test func onlyObserveAndPrepareSkipApproval() {
        let skipping = RiskClass.allCases.filter { !ActionPolicy.requiresImmediateApproval($0) }
        #expect(skipping == [.r0Observe, .r1Prepare])
        #expect(RiskClass.allCases.filter(ActionPolicy.isHardBlocked) == [.r4High])
    }

    @Test func fingerprintTracksFocusAndTarget() {
        let payload = ActionPayload.text("hello")
        let a = ActionExecutor.fingerprint(kind: .insertTextFrontApp, payload: payload, focus: TestSupport.focus())
        let same = ActionExecutor.fingerprint(kind: .insertTextFrontApp, payload: payload, focus: TestSupport.focus())
        let otherWindow = ActionExecutor.fingerprint(
            kind: .insertTextFrontApp, payload: payload, focus: TestSupport.focus(window: "Other")
        )
        let otherApp = ActionExecutor.fingerprint(
            kind: .insertTextFrontApp, payload: payload, focus: TestSupport.focus(bundleID: "com.apple.TextEdit")
        )
        #expect(a == same)
        #expect(a != otherWindow)
        #expect(a != otherApp)
    }
}

@Suite struct OpenURLPolicyTests {
    @Test(arguments: ["https://example.com/a?b=c", "http://localhost:3000", "  https://example.com  "])
    func webURLsAllowed(raw: String) throws {
        let url = try ActionExecutor.validatedWebURL(raw)
        #expect(["http", "https"].contains(url.scheme))
    }

    @Test(arguments: [
        "mailto:someone@example.com", // email must go through prepareMailto (R3), not openURL (R2)
        "file:///etc/passwd",
        "javascript:alert(1)",
        "ssh://host",
        "x-apple.systempreferences:com.apple.preference.security",
        "",
        "not a url"
    ])
    func otherSchemesRejected(raw: String) {
        #expect(throws: ActionExecutorError.self) { try ActionExecutor.validatedWebURL(raw) }
    }
}
