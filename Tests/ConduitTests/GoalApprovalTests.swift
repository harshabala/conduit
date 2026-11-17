@testable import Conduit
import ConduitCore
import Foundation
import Testing

extension StatefulTests {
    @Suite struct GoalApprovalTests {
        init() { TestSupport.isolate() }

        private func item(risk: String, step: String = "s1") throws -> InboxItemDTO {
            let json = """
            {"id":"goal_aaaaaaaaaaaa:\(step)","goal_id":"goal_aaaaaaaaaaaa","goal_title":"Find jobs",
             "step_id":"\(step)","step_title":"Send note","needs":"approval","risk":"\(risk)",
             "reads":["cv.txt"],"writes":["out.txt"],"fingerprint":"abc123","question":null,"note":null}
            """
            return try JSONDecoder().decode(InboxItemDTO.self, from: Data(json.utf8))
        }

        @Test func inboxItemDecodesFromSidecarJSON() throws {
            let i = try item(risk: "R3")
            #expect(i.goalID == "goal_aaaaaaaaaaaa" && i.isApproval && i.writes == ["out.txt"])
        }

        @Test func keyRoundTripsAndRejectsMalformed() {
            let key = GoalApprovalKey.make(goalID: "g", stepID: "s1", fingerprint: "f")
            let parsed = GoalApprovalKey.parse(key)
            #expect(parsed?.goalID == "g" && parsed?.stepID == "s1" && parsed?.fingerprint == "f")
            #expect(GoalApprovalKey.parse("computer_use|a|b|c") == nil)
            #expect(GoalApprovalKey.parse("goal|g|s1") == nil)
            #expect(GoalApprovalKey.parse("goal||s1|f") == nil)
        }

        @Test func approvalTiersBecomeAwaitingActionsWithTheStepsRisk() throws {
            let model = AppModel()
            let pipeline = ActionPipeline()
            for risk in ["R2", "R3"] {
                let a = try #require(pipeline.proposeGoalApproval(on: model, item: item(risk: risk, step: "s\(risk.last!)")))
                #expect(a.status == .awaitingApproval)
                #expect(a.kind == .goalStep)
                #expect(a.risk.rawValue == risk)
                #expect(a.decidedAt == nil)
            }
            #expect(model.pendingApprovals.count == 2)
        }

        @Test func lowAndBlockedTiersNeverBecomeApprovalCards() throws {
            let model = AppModel()
            let pipeline = ActionPipeline()
            for risk in ["R0", "R1", "R4", "R9"] {
                #expect(pipeline.proposeGoalApproval(on: model, item: try item(risk: risk)) == nil)
            }
            #expect(model.actionLog.isEmpty)
        }

        @Test func samePendingStepIsNotProposedTwice() throws {
            let model = AppModel()
            let pipeline = ActionPipeline()
            #expect(pipeline.proposeGoalApproval(on: model, item: try item(risk: "R3")) != nil)
            #expect(pipeline.proposeGoalApproval(on: model, item: try item(risk: "R3")) == nil)
            #expect(model.actionLog.count == 1)
        }

        @Test func decisionsAreAuditedAndSentToTheRuntimeNeverExecuted() async throws {
            let model = AppModel()
            let pipeline = ActionPipeline()
            let sent = SentBox()
            model.goalResolver = { goal, step, body in await sent.add((goal, step, body)); return true }
            let a = try #require(pipeline.proposeGoalApproval(on: model, item: item(risk: "R3", step: "s1")))
            let b = try #require(pipeline.proposeGoalApproval(on: model, item: item(risk: "R3", step: "s2")))
            pipeline.approveAction(on: model, id: a.id)
            pipeline.rejectAction(on: model, id: b.id)
            try await Task.sleep(nanoseconds: 300_000_000)

            let log = model.actionLog
            #expect(log.first { $0.id == a.id }?.status == .succeeded)
            #expect(log.first { $0.id == b.id }?.status == .cancelled)
            #expect(ActionStore.shared.load().contains { $0.id == a.id && $0.status == .succeeded })
            let calls = await sent.items
            let approve = try #require(calls.first { $0.1 == "s1" })
            #expect(approve.2["decision"] as? String == "approve")
            #expect(approve.2["approval_ref"] as? String == a.id)
            #expect(approve.2["fingerprint"] as? String == "abc123")
            #expect(calls.first { $0.1 == "s2" }?.2["decision"] as? String == "reject")
        }

        @Test func executorRefusesGoalSteps() async throws {
            let action = ConduitAction.propose(
                kind: .goalStep, title: "t", detail: "", payload: .text("t"), risk: .r3External,
                objectiveID: nil, planStepID: nil, sessionID: "s", fingerprint: "goal|g|s1|f"
            )
            await #expect(throws: (any Error).self) { _ = try await ActionExecutor.run(action) }
        }

        @Test func aDecidedActionCannotBeDecidedAgain() async throws {
            let model = AppModel()
            let pipeline = ActionPipeline()
            let sent = SentBox()
            model.goalResolver = { g, s, b in await sent.add((g, s, b)); return true }
            let a = try #require(pipeline.proposeGoalApproval(on: model, item: item(risk: "R2")))
            pipeline.rejectAction(on: model, id: a.id)
            pipeline.approveAction(on: model, id: a.id)
            try await Task.sleep(nanoseconds: 200_000_000)
            #expect(await sent.items.count == 1)
            #expect(model.actionLog.first?.status == .cancelled)
        }
    }
}

actor SentBox {
    var items: [(String, String, [String: Any])] = []
    func add(_ x: (String, String, [String: Any])) { items.append(x) }
}

@Suite struct GoalTemplateTests {
    @Test func findRolesBodyCarriesTheProfile() throws {
        var b = ProfileBundle(baseCVText: "CV text")
        b.profile.targetRoles = ["Product Manager"]
        b.profile.locations = ["London"]
        b.profile.salaryFloor = 90_000
        let body = GoalTemplates.findRolesBody(profile: b)
        #expect(body["template"] as? String == "find_roles")
        let p = try #require(body["profile"] as? [String: Any])
        #expect(p["target_roles"] as? [String] == ["Product Manager"])
        #expect(p["base_cv"] as? String == "CV text" && p["salary_floor"] as? Int == 90_000)
        #expect(JSONSerialization.isValidJSONObject(body))
    }
}
