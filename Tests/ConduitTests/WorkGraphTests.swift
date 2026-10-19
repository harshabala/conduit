@testable import Conduit
import Foundation
import Testing

extension StatefulTests {
    @Suite struct WorkGraphTests {
        let model: AppModel
        let graph: WorkGraphService

        init() {
            TestSupport.isolate()
            model = AppModel()
            model.sessionID = "ses_work"
            graph = model.workGraph
        }

        @Test func blankTitleCreatesNothing() {
            #expect(graph.createObjective(on: model, title: "   ") == nil)
            #expect(model.objectives.isEmpty)
        }

        @Test func newObjectiveIsActiveWithFirstStepInProgress() throws {
            let obj = try #require(graph.createObjective(on: model, title: "  Ship v1  "))
            #expect(obj.title == "Ship v1")
            #expect(model.activeObjectiveID == obj.id)
            #expect(model.activeObjective?.plan.steps.count == 5)
            #expect(model.activeObjective?.plan.currentStep?.status == .inProgress)
            #expect(model.activeSession?.objectiveID == obj.id)
            #expect(model.activeObjective?.sessionIDs == ["ses_work"])
        }

        @Test func completingAStepAdvancesAndOnlyOneIsInProgress() throws {
            try #require(graph.createObjective(on: model, title: "Plan") != nil)
            let steps = try #require(model.activeObjective?.plan.steps)
            let revision = try #require(model.activeObjective?.plan.revision)

            graph.updateStepStatus(on: model, stepID: steps[0].id, status: .done)
            var plan = try #require(model.activeObjective?.plan)
            #expect(plan.steps[0].status == .done)
            #expect(plan.steps[1].status == .inProgress)
            #expect(plan.revision == revision + 1)

            graph.updateStepStatus(on: model, stepID: steps[3].id, status: .inProgress)
            plan = try #require(model.activeObjective?.plan)
            #expect(plan.steps.filter { $0.status == .inProgress }.map(\.id) == [steps[3].id])
            #expect(plan.completedCount == 1)
        }

        @Test func unknownStepIsANoOp() throws {
            try #require(graph.createObjective(on: model, title: "Plan") != nil)
            let before = model.activeObjective?.plan
            graph.updateStepStatus(on: model, stepID: "stp_missing", status: .done)
            #expect(model.activeObjective?.plan == before)
        }

        @Test func completingObjectiveSkipsOpenStepsAndSummarisesSession() throws {
            try #require(graph.createObjective(on: model, title: "Wrap up") != nil)
            graph.completeActiveObjective(on: model)
            let obj = try #require(model.activeObjective)
            #expect(obj.status == .completed)
            #expect(obj.plan.steps.allSatisfy { $0.status == .skipped })
            #expect(model.activeSession?.endedAt != nil)
            #expect(model.activeSession?.outcomeSummary.contains("Wrap up") == true)
        }

        @Test func focusTimelineDebouncesAndSkipsExcludedApps() throws {
            try #require(graph.createObjective(on: model, title: "Focus") != nil)
            graph.recordFocusEvent(on: model, TestSupport.focus(window: "A"))
            graph.recordFocusEvent(on: model, TestSupport.focus(window: "A"))
            var excluded = TestSupport.focus(bundleID: "com.agilebits.onepassword7", window: "")
            excluded.isExcluded = true
            graph.recordFocusEvent(on: model, excluded)
            let timeline = try #require(model.activeSession?.appTimeline)
            #expect(timeline.map(\.windowTitle) == ["A"])
            #expect(model.activeObjective?.relatedApps == ["com.apple.Notes"])
        }

        @Test func pausedSensingRecordsNothing() throws {
            try #require(graph.createObjective(on: model, title: "Paused") != nil)
            model.sensingPaused = true
            graph.recordFocusEvent(on: model, TestSupport.focus())
            #expect(model.activeSession?.appTimeline.isEmpty == true)
        }

        @Test func evidenceAttachesToLinkedStep() throws {
            let obj = try #require(graph.createObjective(on: model, title: "Evidence"))
            let stepID = try #require(obj.plan.steps.first?.id)
            var action = ConduitAction.propose(
                kind: .copyToClipboard, title: "Copy", detail: "", payload: .text("x"),
                objectiveID: obj.id, planStepID: stepID, sessionID: model.sessionID, fingerprint: ""
            )
            action.evidence = "Copied 1 characters to clipboard"
            graph.attachEvidenceToPlan(on: model, action: action)
            #expect(model.activeObjective?.plan.steps.first?.evidence == "[Copy to clipboard] Copied 1 characters to clipboard")
        }
    }
}

@Suite struct WorkPlanTests {
    @Test func currentAndNextStepOrdering() {
        var plan = WorkPlan.seedPlan(for: "")
        #expect(plan.steps.first?.description.contains("this objective") == true)
        #expect(plan.currentStep?.id == plan.steps[0].id)
        plan.steps[0].status = .done
        plan.steps[2].status = .inProgress
        #expect(plan.currentStep?.id == plan.steps[2].id)
        #expect(plan.nextStep?.id == plan.steps[3].id)
        plan.steps = plan.steps.map { var s = $0; s.status = .done; return s }
        #expect(plan.currentStep == nil)
        #expect(plan.nextStep == nil)
        #expect(plan.completedCount == 5)
    }

    @Test func promptSnippetNeverLeaksExcludedOrSecureContext() {
        var ctx = TestSupport.focus(window: "Bank — Login")
        ctx.secureFieldActive = true
        #expect(!ctx.promptSnippet.contains("Bank"))
        ctx.secureFieldActive = false
        ctx.isExcluded = true
        #expect(!ctx.promptSnippet.contains("Bank"))
        #expect(ctx.displayLine.contains("excluded"))
    }
}
