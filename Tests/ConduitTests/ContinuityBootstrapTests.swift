import Foundation
import ConduitCore

#if !CONTINUITY_HARNESS
import XCTest
@testable import Conduit

final class ContinuityBootstrapTests: XCTestCase {
    @MainActor func testInitializationFailure() async throws {
        try await BootstrapScenarios.initializationFailure()
    }
    @MainActor func testBootstrapFailure() async throws {
        try await BootstrapScenarios.bootstrapFailure()
    }
    @MainActor func testSuccessfulBootstrap() async throws {
        try await BootstrapScenarios.successfulBootstrap()
    }
    @MainActor func testLegacyInjectionCompatibility() async throws {
        try await BootstrapScenarios.legacyInjection()
    }
}
#else
// Runs the same behavioral scenarios against actual app sources on hosts without XCTest.
@main
struct ContinuityBootstrapHarness {
    @MainActor static func main() async throws {
        try await BootstrapScenarios.initializationFailure()
        print("PASS initialization failure")
        try await BootstrapScenarios.bootstrapFailure()
        print("PASS bootstrap failure")
        try await BootstrapScenarios.successfulBootstrap()
        print("PASS successful bootstrap")
        try await BootstrapScenarios.legacyInjection()
        print("PASS legacy injection")
    }
}
#endif

private struct BootstrapAssertion: Error, CustomStringConvertible {
    let description: String
}

@MainActor
private enum BootstrapScenarios {
    static func check(_ value: Bool, _ message: String) throws {
        if !value { throw BootstrapAssertion(description: message) }
    }

    static func initializationFailure() async throws {
        let fixture = try BootstrapFixture(initializationError: "database unavailable")
        defer { fixture.cleanup() }
        let model = fixture.model
        try check(model.localStatePersistenceBlocked, "init failure must block objective writes immediately")
        try check(model.actionLogPersistenceBlocked, "init failure must block action writes immediately")
        model.loadPersisted()
        await model.loadPersistedContinuity()
        model.persistAllLocalState()
        try check(fixture.objectives.loads == 0 && fixture.actions.loads == 0, "failed live init must never load legacy fallback")
        try check(fixture.objectives.saves == 0 && fixture.actions.saves == 0, "failed live init must never write legacy fallback")
        try check(model.continuityBootstrapState == .failed("database unavailable"), "failed state must survive legacy loader")
        try check(model.status == .error && model.statusDetail.contains("database unavailable"), "existing error UI must explain failure")
        try await checkExecutionBlocked(model)
    }

    static func bootstrapFailure() async throws {
        let fixture = try BootstrapFixture(live: true, failImport: true)
        defer { fixture.cleanup() }
        await fixture.model.loadPersistedContinuity()
        guard case .failed = fixture.model.continuityBootstrapState else {
            throw BootstrapAssertion(description: "bootstrap failure must stay failed")
        }
        fixture.model.loadPersisted()
        fixture.model.persistAllLocalState()
        await fixture.model.flushContinuityWrites()
        try check(fixture.model.localStatePersistenceBlocked && fixture.model.actionLogPersistenceBlocked, "bootstrap failure must block both stores")
        try check(fixture.objectives.loads == 0 && fixture.actions.loads == 0, "bootstrap failure must not fall back to legacy loader")
        try check(fixture.objectives.saves == 0 && fixture.actions.saves == 0, "bootstrap failure must not write legacy stores")
        try check(fixture.model.status == .error, "bootstrap failure must show error status")
        try await checkExecutionBlocked(fixture.model)
    }

    static func successfulBootstrap() async throws {
        let fixture = try BootstrapFixture(live: true)
        defer { fixture.cleanup() }
        let model = fixture.model
        try check(model.continuityBootstrapState == .loading, "live model starts loading")
        try check(model.localStatePersistenceBlocked && model.actionLogPersistenceBlocked, "loading must block writes")
        model.loadPersisted()
        model.persistAllLocalState()
        try check(fixture.objectives.loads == 0 && fixture.actions.loads == 0, "live loading must not use synchronous legacy loader")
        try await checkExecutionBlocked(model)
        model.actionLog = []
        await model.loadPersistedContinuity()
        try check(model.continuityBootstrapState == .ready, "successful bootstrap becomes ready")
        try check(!model.localStatePersistenceBlocked && !model.actionLogPersistenceBlocked, "successful bootstrap releases blockers")
        try check(model.canChat, "configured provider becomes usable after bootstrap")
        try checkReadyAvailability(model)
        try check(model.objectives.map(\.title) == ["Authoritative objective"], "live bootstrap loads authoritative records")
        try check(fixture.objectives.loads == 0 && fixture.actions.loads == 0, "successful live path must not load fallback stores")
    }

    static func legacyInjection() async throws {
        let fixture = try BootstrapFixture()
        defer { fixture.cleanup() }
        try check(!fixture.model.localStatePersistenceBlocked && !fixture.model.actionLogPersistenceBlocked, "intentional legacy injection remains writable")
        fixture.model.openaiAPIKey = "test-key"
        try check(fixture.model.canChat, "intentional legacy injection preserves execution compatibility")
        try checkReadyAvailability(fixture.model)
        await fixture.model.loadPersistedContinuity()
        fixture.model.persistAllLocalState()
        try check(fixture.model.continuityBootstrapState == .ready, "legacy injection becomes ready")
        try checkReadyAvailability(fixture.model)
        try check(fixture.objectives.loads > 0 && fixture.actions.loads > 0, "legacy injection loads supplied stores")
        try check(fixture.objectives.saves > 0 && fixture.actions.saves > 0, "legacy injection writes supplied stores")
    }

    static func checkExecutionBlocked(_ model: AppModel) async throws {
        model.openaiAPIKey = "test-key"
        let expectedMessage: String
        switch model.continuityBootstrapState {
        case .loading:
            expectedMessage = "Loading local continuity history…"
        case .failed(let reason):
            expectedMessage = "Continuity history needs recovery: \(reason)"
        case .ready:
            throw BootstrapAssertion(description: "blocked scenario must be loading or failed")
        }
        try check(model.chatAvailabilityMessage == expectedMessage, "configured chat must explain continuity loading or recovery before credentials")
        let previousIdentity = model.selectedIdentity
        model.selectedIdentity = .hermes
        let hermesMessage = model.chatAvailabilityMessage
        model.selectedIdentity = previousIdentity
        try check(hermesMessage == expectedMessage, "continuity explanation must take priority over engine readiness")
        try check(!model.canChat, "continuity loading or failure must disable configured chat")
        var engineFactoryCalls = 0
        let runtime = RuntimeManager(engineFactory: { _, _, _, _, _ in
            engineFactoryCalls += 1
            return BootstrapEngine()
        })
        runtime.attach(appModel: model)
        try check(!runtime.sendCurrentDraft(promptOverride: "must not run", identityOverride: .workFast), "provider execution must fail closed")
        model.setHermesReadiness(.ready(version: nil))
        try check(!runtime.sendAdvancedPrompt(prompt: "must not run", computerUse: false), "Hermes execution must fail closed")
        try check(engineFactoryCalls == 0, "blocked provider and ready Hermes dispatch must never create an engine")
        // Consent actions cannot execute a platform operation even if this gate regresses.
        var action = ConduitAction.propose(kind: .computerUseConsent, title: "Blocked", detail: "", payload: .text("consent only"), objectiveID: nil, planStepID: nil, sessionID: model.sessionID, fingerprint: "blocked")
        action.status = .approved
        model.actionLog = [action]
        await model.executeAction(id: action.id)
        try check(model.actionLog.first?.status == .approved && !model.isExecutingAction, "blocked action must not execute or change status")
        await model.actions.executeAction(on: model, id: action.id)
        try check(model.actionLog.first?.status == .approved, "direct pipeline entry must also block execution")
    }

    static func checkReadyAvailability(_ model: AppModel) throws {
        try check(model.chatAvailabilityMessage == "Add a key in Settings for \(model.effectiveIdentity.displayName), then send a message.", "ready and legacy credential explanation must remain unchanged")
        let previousIdentity = model.selectedIdentity
        model.selectedIdentity = .hermes
        defer { model.selectedIdentity = previousIdentity }
        try check(model.chatAvailabilityMessage == model.hermesReadiness.detail, "ready and legacy engine explanation must remain unchanged")
    }
}

@MainActor
private final class BootstrapFixture {
    let objectives = BootstrapObjectives()
    let actions = BootstrapActions()
    let model: AppModel
    private let suiteName = "conduit-bootstrap-\(UUID().uuidString)"
    private var directory: URL?

    func cleanup() {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    init(live: Bool = false, failImport: Bool = false, initializationError: String? = nil) throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        var service: ContinuityService?
        if live {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("conduit-bootstrap-\(UUID().uuidString)")
            self.directory = directory
            let store = try SQLiteContinuityStore(url: directory.appendingPathComponent("continuity.sqlite"))
            let importedObjectives = BootstrapObjectives()
            importedObjectives.failLoad = failImport
            importedObjectives.items = [Objective.create(title: "Authoritative objective")]
            service = ContinuityService(store: store, migrator: LegacyContinuityMigrator(store: store, objectiveStore: importedObjectives, actionStore: BootstrapActions()))
        }
        model = AppModel(credentialsSaver: { _ in }, workGraph: WorkGraphService(store: objectives, defaults: defaults, continuityService: service), credentialsDefaults: defaults, credentialsKeychain: BootstrapKeychain(), actionPipeline: ActionPipeline(actionStore: actions, continuityService: service), continuityService: service, continuityInitializationError: initializationError)
    }
}

private struct BootstrapEngine: ExecutionEngine {
    let id = IdentityID.workFast.rawValue
    func readiness() async -> EngineReadiness { .ready }
    func start(_ request: EngineRequest) -> AsyncStream<EngineEvent> {
        AsyncStream { $0.finish() }
    }
    func cancel(runID: UUID) async -> CancellationResult { .alreadyExited }
}

private final class BootstrapObjectives: ObjectiveStoreProtocol {
    var loads = 0
    var saves = 0
    var failLoad = false
    var items: [Objective] = []
    func loadObjectives() -> Result<[Objective], ObjectiveStoreError> {
        loads += 1
        if failLoad { return .failure(.readFailed(collection: .objectives, underlying: BootstrapAssertion(description: "import unavailable"))) }
        return .success(items)
    }
    func loadSessions() -> Result<[WorkSessionRecord], ObjectiveStoreError> { loads += 1; return .success([]) }
    func saveObjectives(_ items: [Objective]) -> Result<Void, ObjectiveStoreError> { saves += 1; return .success(()) }
    func saveSessions(_ items: [WorkSessionRecord]) -> Result<Void, ObjectiveStoreError> { saves += 1; return .success(()) }
}

private final class BootstrapActions: ActionStoreProtocol {
    var loads = 0
    var saves = 0
    func load() -> Result<[ConduitAction], ActionStoreError> { loads += 1; return .success([]) }
    func save(_ actions: [ConduitAction]) -> Result<Void, ActionStoreError> { saves += 1; return .success(()) }
}

private final class BootstrapKeychain: KeychainStoreProtocol {
    func read(account: KeychainAccount) throws -> String? { "test-key" }
    func set(_ value: String, account: KeychainAccount) throws {}
    func delete(account: KeychainAccount) throws {}
}
