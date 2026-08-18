import Foundation
import XCTest
@testable import Conduit

final class ObjectivePersistenceTests: XCTestCase {
    func testCompletingObjectiveClearsActiveIDAndAllowsNewObjective() {
        let model = makeModel()
        let objective = Objective.create(title: "Finish the review")
        model.objectives = [objective]
        model.activeObjectiveID = objective.id
        model.sessions = [WorkSessionRecord.start(objectiveID: objective.id, sessionID: model.sessionID)]

        model.completeActiveObjective()

        XCTAssertNil(model.activeObjectiveID)
        XCTAssertEqual(model.objectives.first?.status, .completed)
        XCTAssertNotNil(model.createObjective(title: "Start a new review"))
        XCTAssertEqual(model.activeObjective?.title, "Start a new review")
    }

    func testAbandoningObjectiveClearsActiveIDAndAllowsNewObjective() {
        let model = makeModel()
        let objective = Objective.create(title: "Abandon this review")
        model.objectives = [objective]
        model.activeObjectiveID = objective.id
        model.sessions = [WorkSessionRecord.start(objectiveID: objective.id, sessionID: model.sessionID)]

        model.abandonActiveObjective()

        XCTAssertNil(model.activeObjectiveID)
        XCTAssertEqual(model.objectives.first?.status, .abandoned)
        XCTAssertNotNil(model.createObjective(title: "Try a different review"))
        XCTAssertEqual(model.activeObjective?.title, "Try a different review")
    }

    func testCredentialSaveFailureKeepsOnboardingIncompleteAndRetryable() {
        var shouldFail = true
        let model = AppModel(credentialsSaver: { _ in
            if shouldFail { throw TestPersistenceError.expected }
        })
        model.onboardingStep = .ready

        XCTAssertFalse(model.completeOnboarding())
        XCTAssertFalse(model.hasCompletedOnboarding)
        XCTAssertEqual(model.onboardingStep, .connect)
        XCTAssertTrue(model.settingsFlash?.localizedCaseInsensitiveContains("save") == true)

        shouldFail = false
        XCTAssertTrue(model.completeOnboarding())
        XCTAssertTrue(model.hasCompletedOnboarding)
    }

    private func makeModel() -> AppModel {
        let defaults = UserDefaults(suiteName: "conduit-objective-tests-\(UUID().uuidString)")!
        return AppModel(
            credentialsSaver: { _ in },
            workGraph: WorkGraphService(store: InMemoryObjectiveStore(), defaults: defaults)
        )
    }
}

private enum TestPersistenceError: Error {
    case expected
}

private final class InMemoryObjectiveStore: ObjectiveStoreProtocol {
    var objectives: [Objective] = []
    var sessions: [WorkSessionRecord] = []

    func loadObjectives() -> [Objective] { objectives }
    func saveObjectives(_ items: [Objective]) { objectives = items }
    func loadSessions() -> [WorkSessionRecord] { sessions }
    func saveSessions(_ items: [WorkSessionRecord]) { sessions = items }
}
