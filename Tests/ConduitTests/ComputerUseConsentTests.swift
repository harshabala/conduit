@testable import Conduit
import Testing

/// One-shot computer-use consent: an approval is bound to the exact prompt it was granted for.
extension StatefulTests {
    @Suite struct ComputerUseConsentTests {
        let model: AppModel
        let pipeline: ActionPipeline

        init() {
            TestSupport.isolate()
            model = AppModel()
            model.sessionID = "ses_test"
            pipeline = model.actions
        }

        @Test func promptHashIsStableAndDistinct() {
            #expect(ActionPipeline.stablePromptHash("describe the window") == ActionPipeline.stablePromptHash("describe the window"))
            #expect(ActionPipeline.stablePromptHash("a") != ActionPipeline.stablePromptHash("b"))
        }

        @Test func auditPreviewIsTruncated() {
            let long = String(repeating: "x", count: 500)
            let preview = ActionPipeline.truncatedCUPreview(long)
            #expect(preview.count == 121)
            #expect(preview.hasSuffix("…"))
            #expect(ActionPipeline.truncatedCUPreview("short") == "short")
        }

        @Test func firstRequestProposesR3ApprovalAndBlocks() {
            let proceed = pipeline.requireComputerUseApprovalIfNeeded(
                on: model, wantCU: true, promptPreview: "run it", originTab: .chat
            )
            #expect(!proceed)
            #expect(model.selectedTab == .actions)
            let pending = model.pendingApprovals
            #expect(pending.count == 1)
            #expect(pending.first?.kind == .computerUseConsent)
            #expect(pending.first?.risk == .r3External)
        }

        @Test func noComputerUseNeedsNoApproval() {
            #expect(pipeline.requireComputerUseApprovalIfNeeded(on: model, wantCU: false, promptPreview: "x", originTab: .chat))
            #expect(model.actionLog.isEmpty)
        }

        @Test func repeatedRequestsReuseOnePendingRow() {
            _ = pipeline.requireComputerUseApprovalIfNeeded(on: model, wantCU: true, promptPreview: "one", originTab: .chat)
            _ = pipeline.requireComputerUseApprovalIfNeeded(on: model, wantCU: true, promptPreview: "two", originTab: .work)
            #expect(model.pendingApprovals.count == 1)
            #expect(model.pendingApprovals.first?.payload.text == "two")
            #expect(model.pendingApprovals.first?.payload.originTab == "work")
        }

        @Test func approvalIsConsumedOnceForTheSamePrompt() throws {
            let action = pipeline.proposeComputerUseApproval(on: model, promptPreview: "same prompt", originTab: .work)
            pipeline.approveAction(on: model, id: action.id)
            #expect(model.computerUseApprovedForNextRun)
            #expect(model.selectedTab == .work)
            #expect(model.actionLog.first?.status == .succeeded)

            #expect(pipeline.requireComputerUseApprovalIfNeeded(on: model, wantCU: true, promptPreview: "same prompt", originTab: .work))
            #expect(pipeline.consumeComputerUseApprovalIfNeeded(on: model, wantCU: true, promptPreview: "same prompt"))
            // One-shot: a second run needs a new approval.
            #expect(!model.computerUseApprovedForNextRun)
            #expect(!pipeline.consumeComputerUseApprovalIfNeeded(on: model, wantCU: true, promptPreview: "same prompt"))
        }

        @Test func editedPromptInvalidatesApproval() {
            let action = pipeline.proposeComputerUseApproval(on: model, promptPreview: "approved text", originTab: .chat)
            pipeline.approveAction(on: model, id: action.id)
            #expect(!pipeline.consumeComputerUseApprovalIfNeeded(on: model, wantCU: true, promptPreview: "approved text, then more"))
            #expect(!model.computerUseApprovedForNextRun)
            #expect(model.computerUseApprovedPromptHash == nil)
        }

        @Test func approvalBindsToFullPromptNotTruncatedPreview() {
            let long = String(repeating: "a", count: 200)
            let action = pipeline.proposeComputerUseApproval(on: model, promptPreview: long, originTab: .chat)
            pipeline.approveAction(on: model, id: action.id)
            #expect(!pipeline.consumeComputerUseApprovalIfNeeded(on: model, wantCU: true, promptPreview: String(long.prefix(120))))
        }

        @Test func rejectingAStaleRowKeepsTheActiveGrant() {
            let granted = pipeline.proposeComputerUseApproval(on: model, promptPreview: "p", originTab: .chat)
            pipeline.approveAction(on: model, id: granted.id)
            let stale = pipeline.proposeComputerUseApproval(on: model, promptPreview: "q", originTab: .chat)
            pipeline.rejectAction(on: model, id: stale.id)
            #expect(model.computerUseApprovedForNextRun)
            pipeline.rejectAction(on: model, id: granted.id)
            #expect(!model.computerUseApprovedForNextRun)
        }

        @Test func insertTextApprovalIsVoidWhenFocusChanged() {
            model.lastFocusContext = TestSupport.focus(window: "Draft")
            let fp = ActionExecutor.fingerprint(kind: .insertTextFrontApp, payload: .text("hi"), focus: model.lastFocusContext)
            let action = ConduitAction.propose(
                kind: .insertTextFrontApp, title: "Insert", detail: "", payload: .text("hi"),
                objectiveID: nil, planStepID: nil, sessionID: model.sessionID, fingerprint: fp
            )
            model.actionLog.insert(action, at: 0)
            model.lastFocusContext = TestSupport.focus(window: "Someone else's doc")
            pipeline.approveAction(on: model, id: action.id)
            #expect(model.actionLog.first?.status == .cancelled)
            #expect(model.actionLog.first?.errorMessage?.contains("Target changed") == true)
        }
    }
}
