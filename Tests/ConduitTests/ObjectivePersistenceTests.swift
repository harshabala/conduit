import Foundation
import XCTest
@testable import Conduit

final class ObjectivePersistenceTests: XCTestCase {
    private var defaultSuiteNames: [String] = []

    override func tearDown() {
        for suiteName in defaultSuiteNames {
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
        }
        defaultSuiteNames.removeAll()
        super.tearDown()
    }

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

    func testCompletingObjectivePersistsClearedActiveIDAcrossReload() {
        let store = InMemoryObjectiveStore()
        let defaults = makeDefaults()
        let model = makeModel(store: store, defaults: defaults)
        let objective = model.createObjective(title: "Finish and reload the review")!

        model.completeActiveObjective()

        XCTAssertNil(model.activeObjectiveID)
        XCTAssertNil(defaults.string(forKey: model.workGraph.activeObjectiveKey))

        let freshModel = makeModel(store: store, defaults: defaults)
        freshModel.loadPersisted()

        XCTAssertNil(freshModel.activeObjectiveID)
        XCTAssertEqual(freshModel.objectives.first(where: { $0.id == objective.id })?.status, .completed)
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

    func testAbandoningObjectivePersistsClearedActiveIDAcrossReload() {
        let store = InMemoryObjectiveStore()
        let defaults = makeDefaults()
        let model = makeModel(store: store, defaults: defaults)
        let objective = model.createObjective(title: "Abandon and reload the review")!

        model.abandonActiveObjective()

        XCTAssertNil(model.activeObjectiveID)
        XCTAssertNil(defaults.string(forKey: model.workGraph.activeObjectiveKey))

        let freshModel = makeModel(store: store, defaults: defaults)
        freshModel.loadPersisted()

        XCTAssertNil(freshModel.activeObjectiveID)
        XCTAssertEqual(freshModel.objectives.first(where: { $0.id == objective.id })?.status, .abandoned)
    }

    func testLoadingCompletedActiveObjectiveRepairsPersistedActiveID() {
        let store = InMemoryObjectiveStore()
        let defaults = makeDefaults()
        let objective = Objective.create(title: "Already completed")
        store.objectives = [Objective(
            id: objective.id,
            title: objective.title,
            desiredOutcome: objective.desiredOutcome,
            status: .completed,
            createdAt: objective.createdAt,
            lastActiveAt: objective.lastActiveAt,
            relatedPeople: objective.relatedPeople,
            relatedApps: objective.relatedApps,
            constraints: objective.constraints,
            successCondition: objective.successCondition,
            plan: objective.plan,
            sessionIDs: objective.sessionIDs
        )]
        defaults.set(objective.id, forKey: WorkGraphService().activeObjectiveKey)

        let result = WorkGraphService(store: store, defaults: defaults).load()

        XCTAssertNil(result.activeID)
        XCTAssertNil(defaults.string(forKey: WorkGraphService().activeObjectiveKey))
    }

    func testLoadingMissingObjectiveFileRepairsStalePersistedActiveID() {
        let store = InMemoryObjectiveStore(objectiveLoadResult: .success([]))
        let defaults = makeDefaults()
        defaults.set("missing-objective", forKey: WorkGraphService().activeObjectiveKey)

        let result = WorkGraphService(store: store, defaults: defaults).load()

        XCTAssertNil(result.activeID)
        XCTAssertNil(defaults.string(forKey: WorkGraphService().activeObjectiveKey))
    }

    func testPartialLocalStateLoadBlocksShutdownPersistence() {
        let session = WorkSessionRecord.start(objectiveID: "recoverable", sessionID: "session")
        let store = InMemoryObjectiveStore(
            objectiveLoadResult: .failure(
                .decodeFailed(collection: .objectives, underlying: TestPersistenceError.expected)
            ),
            sessionLoadResult: .success([session])
        )
        let model = makeModel(store: store)
        model.sessionID = "session"

        model.loadPersisted()
        model.endCurrentSessionSummary()
        model.persistAllLocalState()

        XCTAssertEqual(store.saveObjectivesCallCount, 0)
        XCTAssertEqual(store.saveSessionsCallCount, 0)
    }

    func testValidLocalStateLoadStillPersistsOnShutdown() {
        let objective = Objective.create(title: "Keep this objective")
        let session = WorkSessionRecord.start(objectiveID: objective.id, sessionID: "session")
        let store = InMemoryObjectiveStore(
            objectiveLoadResult: .success([objective]),
            sessionLoadResult: .success([session])
        )
        let model = makeModel(store: store)

        model.loadPersisted()
        model.persistObjectivesAndSessions()

        XCTAssertEqual(store.saveObjectivesCallCount, 1)
        XCTAssertEqual(store.saveSessionsCallCount, 1)
    }

    func testObjectiveSaveFailureDoesNotUpdateActiveDefaultOrClaimSuccess() {
        let defaults = makeDefaults()
        let previousActiveID = "previous-objective"
        defaults.set(previousActiveID, forKey: WorkGraphService().activeObjectiveKey)
        let store = InMemoryObjectiveStore(objectiveSaveShouldFail: true)
        let model = makeModel(store: store, defaults: defaults)

        let objective = model.createObjective(title: "Cannot save this objective")

        XCTAssertNil(objective)
        XCTAssertEqual(
            defaults.string(forKey: model.workGraph.activeObjectiveKey),
            previousActiveID
        )
        XCTAssertTrue(model.actionFeedback?.localizedCaseInsensitiveContains("save") == true)
        XCTAssertNotNil(model.localStateLoadError)
    }

    func testActionStoreTreatsMissingAuditAsEmptyButReportsMalformedAudit() throws {
        let root = makeTemporaryDirectory()
        let store = ActionStore(rootURL: root)

        guard case let .success(actions) = store.load() else {
            return XCTFail("A missing action audit should load as an empty default")
        }
        XCTAssertTrue(actions.isEmpty)

        try Data("not-json".utf8)
            .write(to: root.appendingPathComponent("action_audit.json"))

        guard case let .failure(error) = store.load() else {
            return XCTFail("Malformed action audit data should remain an error")
        }
        guard case .decodeFailed = error else {
            return XCTFail("Expected a typed action-audit decode failure, got \(error)")
        }
    }

    func testMalformedActionAuditPreservesExistingActionsAndBlocksShutdownPersistence() {
        let recoverableAction = ConduitAction.propose(
            kind: .copyToClipboard,
            title: "Recoverable action",
            detail: "Keep this row in memory",
            payload: .text("recoverable"),
            objectiveID: nil,
            planStepID: nil,
            sessionID: "session",
            fingerprint: "recoverable"
        )
        let actionStore = InMemoryActionStore(
            loadResult: .failure(.decodeFailed(underlying: TestPersistenceError.expected))
        )
        let model = makeModel(actionStore: actionStore)
        model.actionLog = [recoverableAction]

        model.loadPersisted()
        model.persistAllLocalState()

        XCTAssertEqual(model.actionLog, [recoverableAction])
        XCTAssertTrue(model.actionLogPersistenceBlocked)
        XCTAssertEqual(actionStore.saveCallCount, 0)
        guard case .decodeFailed = model.actionLoadError else {
            return XCTFail("Expected the malformed action-audit error in AppModel state")
        }
    }

    func testActionAuditSaveFailureSurfacesThroughActionFeedback() throws {
        let root = makeTemporaryDirectory()
        let store = ActionStore(rootURL: root)
        let model = makeModel(actionStore: store)

        model.loadPersisted()

        try FileManager.default.removeItem(at: root)
        try Data("not-a-directory".utf8).write(to: root)
        model.persistActionAudit()

        XCTAssertTrue(model.actionFeedback?.localizedCaseInsensitiveContains("save") == true)
    }

    func testMissingAppSupportJSONFileReturnsEmptyDefault() {
        let root = makeTemporaryDirectory()
        let result: Result<[String]?, AppSupportJSON.LoadError> =
            AppSupportJSON.loadResult(filename: "missing.json", rootURL: root)

        guard case .success(nil) = result else {
            return XCTFail("A missing file should return an empty default")
        }
    }

    func testInaccessibleAppSupportJSONDirectoryReturnsTypedError() throws {
        let root = makeTemporaryDirectory().appendingPathComponent("blocked")
        try Data("not a directory".utf8).write(to: root)

        let result: Result<[String]?, AppSupportJSON.LoadError> =
            AppSupportJSON.loadResult(filename: "missing.json", rootURL: root)

        guard case let .failure(error) = result else {
            return XCTFail("An inaccessible directory should return an error")
        }
        guard case let .directoryCreationFailed(directory, underlying) = error else {
            return XCTFail("Expected a typed directory creation failure, got \(error)")
        }
        XCTAssertEqual(directory, root)
        XCTAssertTrue(underlying is CocoaError)
    }

    func testCredentialSaveFailureKeepsOnboardingIncompleteAndRetryable() {
        var shouldFail = true
        let defaults = makeDefaults()
        let model = AppModel(credentialsSaver: { _ in
            if shouldFail { throw TestPersistenceError.expected }
        }, credentialsDefaults: defaults)
        model.onboardingStep = .ready

        XCTAssertFalse(model.completeOnboarding())
        XCTAssertFalse(model.hasCompletedOnboarding)
        XCTAssertEqual(model.onboardingStep, .connect)
        XCTAssertTrue(model.settingsFlash?.localizedCaseInsensitiveContains("save") == true)

        shouldFail = false
        XCTAssertTrue(model.completeOnboarding())
        XCTAssertTrue(model.hasCompletedOnboarding)
    }

    func testFailedCredentialSaveRollsBackPartialKeychainBeforeFreshLoad() {
        let defaults = makeDefaults()
        let keychain = InMemoryKeychainStore(failOnSet: .gemini)
        let model = AppModel(
            credentialsSaver: { _ in },
            credentialsDefaults: defaults,
            credentialsKeychain: keychain
        )
        model.openaiAPIKey = "openai-secret"
        model.geminiAPIKey = "gemini-secret"

        XCTAssertThrowsError(
            try CredentialsStore.save(from: model, defaults: defaults, keychain: keychain)
        )
        XCTAssertEqual(keychain.setAccounts, [.openai, .gemini])
        XCTAssertNil(keychain.value(for: .openai))

        let freshModel = AppModel(
            credentialsSaver: { _ in },
            credentialsDefaults: defaults,
            credentialsKeychain: keychain
        )
        CredentialsStore.loadInto(freshModel, defaults: defaults, keychain: keychain)

        XCTAssertFalse(freshModel.hasCompletedOnboarding)
        XCTAssertEqual(freshModel.openaiAPIKey, "")
        XCTAssertEqual(freshModel.geminiAPIKey, "")
    }

    func testStoredCredentialDoesNotImplicitlyCompleteOnboarding() {
        let defaults = makeDefaults()
        let keychain = InMemoryKeychainStore()
        try? keychain.set("openai-secret", account: .openai)
        let model = AppModel(
            credentialsSaver: { _ in },
            credentialsDefaults: defaults,
            credentialsKeychain: keychain
        )

        CredentialsStore.loadInto(model, defaults: defaults, keychain: keychain)

        XCTAssertEqual(model.openaiAPIKey, "openai-secret")
        XCTAssertFalse(model.hasCompletedOnboarding)
        XCTAssertFalse(defaults.bool(forKey: CredentialsStore.onboardingKey))
    }

    func testCredentialSaveDoesNotDeleteWhenPriorKeychainReadFails() {
        let defaults = makeDefaults()
        let keychain = InMemoryKeychainStore(
            failOnSet: .gemini,
            failOnRead: .openai
        )
        try? keychain.set("existing-openai-secret", account: .openai)
        let model = AppModel(
            credentialsSaver: { _ in },
            credentialsDefaults: defaults,
            credentialsKeychain: keychain
        )
        model.openaiAPIKey = "replacement-openai-secret"
        model.geminiAPIKey = "gemini-secret"

        XCTAssertThrowsError(try CredentialsStore.save(from: model, defaults: defaults, keychain: keychain)) { error in
            guard case let .keychainReadFailed(account, underlying) = error as? CredentialsStoreError else {
                return XCTFail("Expected a typed Keychain read failure, got \(error)")
            }
            XCTAssertEqual(account, .openai)
            XCTAssertTrue(underlying is CredentialStoreTestError)
        }
        XCTAssertFalse(keychain.deleteAccounts.contains(.openai))
        XCTAssertEqual(keychain.value(for: .openai), "existing-openai-secret")
    }

    func testLoadPersistedSurfacesCredentialReadFailureInModelState() {
        let defaults = makeDefaults()
        let keychain = InMemoryKeychainStore(failOnRead: .openai)
        let model = makeModel(defaults: defaults, keychain: keychain)
        model.openaiAPIKey = "existing-openai-secret"

        model.loadPersisted()

        guard case let .keychainReadFailed(account, underlying) = model.credentialsLoadError else {
            return XCTFail("Expected a typed Keychain read failure in AppModel state")
        }
        XCTAssertEqual(account, .openai)
        XCTAssertTrue(underlying is CredentialStoreTestError)
        XCTAssertTrue(model.settingsFlash?.localizedCaseInsensitiveContains("keychain") == true)
        XCTAssertEqual(model.openaiAPIKey, "existing-openai-secret")
    }

    func testSuccessfulCredentialSaveClearsPreviousCredentialLoadError() {
        let defaults = makeDefaults()
        let keychain = InMemoryKeychainStore(failOnRead: .openai)
        let model = makeModel(defaults: defaults, keychain: keychain)

        model.loadPersisted()
        XCTAssertNotNil(model.credentialsLoadError)

        keychain.failOnRead = nil
        XCTAssertTrue(model.saveSettings())
        XCTAssertNil(model.credentialsLoadError)
    }

    func testMalformedObjectiveLoadSurfacesErrorAndPreservesSessions() {
        let defaults = makeDefaults()
        let session = WorkSessionRecord.start(objectiveID: "obj_recoverable", sessionID: "ses_recoverable")
        let store = InMemoryObjectiveStore(
            objectiveLoadResult: .failure(
                .decodeFailed(collection: .objectives, underlying: TestPersistenceError.expected)
            ),
            sessionLoadResult: .success([session])
        )
        let model = makeModel(store: store, defaults: defaults)

        model.loadPersisted()

        XCTAssertTrue(model.objectives.isEmpty)
        XCTAssertEqual(model.sessions, [session])
        guard let loadError = model.localStateLoadError else {
            return XCTFail("Expected a typed local-state load failure")
        }
        guard case let .decodeFailed(collection, underlying) = loadError.failures.first else {
            return XCTFail("Expected an objective decode failure, got \(loadError)")
        }
        XCTAssertEqual(collection, .objectives)
        XCTAssertTrue(underlying is TestPersistenceError)
        XCTAssertTrue(model.settingsFlash?.localizedCaseInsensitiveContains("local") == true)
    }

    func testMalformedSessionLoadSurfacesErrorAndPreservesObjectives() {
        let defaults = makeDefaults()
        let objective = Objective.create(title: "Recover the objective")
        let store = InMemoryObjectiveStore(
            objectiveLoadResult: .success([objective]),
            sessionLoadResult: .failure(
                .readFailed(collection: .sessions, underlying: TestPersistenceError.expected)
            )
        )
        let model = makeModel(store: store, defaults: defaults)

        model.loadPersisted()

        XCTAssertEqual(model.objectives, [objective])
        XCTAssertTrue(model.sessions.isEmpty)
        guard let loadError = model.localStateLoadError else {
            return XCTFail("Expected a typed local-state load failure")
        }
        guard case let .readFailed(collection, underlying) = loadError.failures.first else {
            return XCTFail("Expected a session read failure, got \(loadError)")
        }
        XCTAssertEqual(collection, .sessions)
        XCTAssertTrue(underlying is TestPersistenceError)
    }

    func testCredentialLoadDoesNotReplaceExistingCredentialWhenKeychainReadFails() {
        let defaults = makeDefaults()
        let keychain = InMemoryKeychainStore(failOnRead: .openai)
        let model = makeModel(defaults: defaults, keychain: keychain)
        model.openaiAPIKey = "existing-openai-secret"

        let loadError = CredentialsStore.loadInto(model, defaults: defaults, keychain: keychain)

        guard let loadError else {
            XCTFail("Expected a typed Keychain read failure")
            return
        }
        guard case let .keychainReadFailed(account, underlying) = loadError else {
            XCTFail("Expected a typed Keychain read failure, got \(loadError)")
            return
        }
        XCTAssertEqual(account, .openai)
        XCTAssertTrue(underlying is CredentialStoreTestError)

        XCTAssertEqual(model.openaiAPIKey, "existing-openai-secret")
    }

    private func makeModel(
        store: InMemoryObjectiveStore = InMemoryObjectiveStore(),
        defaults: UserDefaults? = nil,
        keychain: KeychainStoreProtocol = InMemoryKeychainStore(),
        actionStore: ActionStoreProtocol = InMemoryActionStore()
    ) -> AppModel {
        let defaults = defaults ?? makeDefaults()
        return AppModel(
            credentialsSaver: { _ in },
            workGraph: WorkGraphService(store: store, defaults: defaults),
            credentialsDefaults: defaults,
            credentialsKeychain: keychain,
            actionPipeline: ActionPipeline(actionStore: actionStore)
        )
    }

    private func makeDefaults() -> UserDefaults {
        let suiteName = "conduit-objective-tests-\(UUID().uuidString)"
        defaultSuiteNames.append(suiteName)
        return UserDefaults(suiteName: suiteName)!
    }

    private func makeTemporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("conduit-persistence-tests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }
}

private enum TestPersistenceError: Error {
    case expected
}

private final class InMemoryObjectiveStore: ObjectiveStoreProtocol {
    var objectives: [Objective] = []
    var sessions: [WorkSessionRecord] = []
    private let objectiveSaveShouldFail: Bool
    private(set) var saveObjectivesCallCount = 0
    private(set) var saveSessionsCallCount = 0
    private var objectiveLoadResult: Result<[Objective], ObjectiveStoreError>?
    private var sessionLoadResult: Result<[WorkSessionRecord], ObjectiveStoreError>?

    init(
        objectiveLoadResult: Result<[Objective], ObjectiveStoreError>? = nil,
        sessionLoadResult: Result<[WorkSessionRecord], ObjectiveStoreError>? = nil,
        objectiveSaveShouldFail: Bool = false
    ) {
        self.objectiveLoadResult = objectiveLoadResult
        self.sessionLoadResult = sessionLoadResult
        self.objectiveSaveShouldFail = objectiveSaveShouldFail
    }

    func loadObjectives() -> Result<[Objective], ObjectiveStoreError> {
        objectiveLoadResult ?? .success(objectives)
    }

    @discardableResult
    func saveObjectives(_ items: [Objective]) -> Result<Void, ObjectiveStoreError> {
        saveObjectivesCallCount += 1
        if objectiveSaveShouldFail {
            return .failure(.writeFailed(collection: .objectives, underlying: TestPersistenceError.expected))
        }
        objectives = items
        objectiveLoadResult = nil
        return .success(())
    }

    func loadSessions() -> Result<[WorkSessionRecord], ObjectiveStoreError> {
        sessionLoadResult ?? .success(sessions)
    }

    @discardableResult
    func saveSessions(_ items: [WorkSessionRecord]) -> Result<Void, ObjectiveStoreError> {
        saveSessionsCallCount += 1
        sessions = items
        sessionLoadResult = nil
        return .success(())
    }
}

private final class InMemoryActionStore: ActionStoreProtocol {
    private let loadResult: Result<[ConduitAction], ActionStoreError>
    private(set) var saveCallCount = 0

    init(
        loadResult: Result<[ConduitAction], ActionStoreError> = .success([])
    ) {
        self.loadResult = loadResult
    }

    func load() -> Result<[ConduitAction], ActionStoreError> {
        loadResult
    }

    @discardableResult
    func save(_ actions: [ConduitAction]) -> Result<Void, ActionStoreError> {
        saveCallCount += 1
        return .success(())
    }
}

private final class InMemoryKeychainStore: KeychainStoreProtocol {
    private var values: [String: String] = [:]
    private let failOnSet: KeychainAccount?
    var failOnRead: KeychainAccount?
    private var hasFailed = false
    private(set) var setAccounts: [KeychainAccount] = []
    private(set) var deleteAccounts: [KeychainAccount] = []

    init(
        failOnSet: KeychainAccount? = nil,
        failOnRead: KeychainAccount? = nil
    ) {
        self.failOnSet = failOnSet
        self.failOnRead = failOnRead
    }

    func value(for account: KeychainAccount) -> String? {
        values[account.rawValue]
    }

    func set(_ value: String, account: KeychainAccount) throws {
        setAccounts.append(account)
        if account == failOnSet && !hasFailed {
            hasFailed = true
            throw CredentialStoreTestError.expected
        }
        values[account.rawValue] = value
    }

    func read(account: KeychainAccount) throws -> String? {
        if account == failOnRead {
            throw CredentialStoreTestError.readFailed
        }
        values[account.rawValue]
    }

    func delete(account: KeychainAccount) throws {
        deleteAccounts.append(account)
        values.removeValue(forKey: account.rawValue)
    }
}

private enum CredentialStoreTestError: Error {
    case expected
    case readFailed
}
