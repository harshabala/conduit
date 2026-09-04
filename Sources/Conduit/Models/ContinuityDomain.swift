import Foundation

enum ContinuityRecordKind: String, Codable, CaseIterable, Sendable {
    case objective
    case continuityEvent = "continuity_event"
    case contextSnapshot = "context_snapshot"
    case engineRun = "engine_run"
    case approvalRecord = "approval_record"
    case actionEvidence = "action_evidence"
    case sessionSummary = "session_summary"
}

enum ContinuityEventKind: String, Codable, CaseIterable, Sendable {
    case objectiveCreated = "objective_created"
    case objectiveUpdated = "objective_updated"
    case contextChanged = "context_changed"
    case sessionStarted = "session_started"
    case sessionEnded = "session_ended"
    case engineStarted = "engine_started"
    case engineCompleted = "engine_completed"
    case engineFailed = "engine_failed"
    case actionRecorded = "action_recorded"
    case recoveryRequired = "recovery_required"
}

enum ContinuitySource: String, Codable, CaseIterable, Sendable {
    case user
    case system
    case focusSensor = "focus_sensor"
    case engine
    case action
    case migration
}

struct ContinuityEvent: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let objectiveID: String
    let kind: ContinuityEventKind
    let timestamp: Date
    let source: ContinuitySource
    let summary: String
    let metadata: [String: String]

    init(
        id: UUID = UUID(),
        objectiveID: String,
        kind: ContinuityEventKind,
        timestamp: Date = Date(),
        source: ContinuitySource,
        summary: String,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.objectiveID = objectiveID
        self.kind = kind
        self.timestamp = timestamp
        self.source = source
        self.summary = summary
        self.metadata = metadata
    }
}

enum ContextSensitivity: String, Codable, CaseIterable, Sendable {
    case metadataOnly = "metadata_only"
    case userApprovedSnippet = "user_approved_snippet"
}

struct ContextSnapshot: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let objectiveID: String?
    let capturedAt: Date
    let source: ContinuitySource
    let sensitivity: ContextSensitivity
    let appBundleID: String?
    let appName: String?
    let normalizedWindowTitle: String?
    let snippet: String?
    let pinned: Bool

    init(
        id: UUID = UUID(),
        objectiveID: String?,
        capturedAt: Date = Date(),
        source: ContinuitySource,
        sensitivity: ContextSensitivity = .metadataOnly,
        appBundleID: String? = nil,
        appName: String? = nil,
        normalizedWindowTitle: String? = nil,
        snippet: String? = nil,
        pinned: Bool = false
    ) {
        self.id = id
        self.objectiveID = objectiveID
        self.capturedAt = capturedAt
        self.source = source
        self.sensitivity = sensitivity
        self.appBundleID = appBundleID
        self.appName = appName
        self.normalizedWindowTitle = normalizedWindowTitle
        self.snippet = snippet
        self.pinned = pinned
    }
}

enum EngineRunRecordStatus: String, Codable, CaseIterable, Sendable {
    case preparing
    case thinking
    case responding
    case awaitingApproval = "awaiting_approval"
    case cancelling
    case cancelled
    case completed
    case failed
}

struct EngineRun: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let objectiveID: String?
    let runID: UUID
    let engineID: String
    let status: EngineRunRecordStatus
    let startedAt: Date
    let endedAt: Date?
    let contextDigest: String
    let failureMessage: String?

    init(
        id: UUID = UUID(),
        objectiveID: String?,
        runID: UUID,
        engineID: String,
        status: EngineRunRecordStatus,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        contextDigest: String,
        failureMessage: String? = nil
    ) {
        self.id = id
        self.objectiveID = objectiveID
        self.runID = runID
        self.engineID = engineID
        self.status = status
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.contextDigest = contextDigest
        self.failureMessage = failureMessage
    }
}

struct ApprovalRecord: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let objectiveID: String?
    let runID: UUID?
    let digest: String
    let actionKind: String
    let targetSummary: String
    let riskSummary: String
    let requestedAt: Date
    let decidedAt: Date?
    let approved: Bool?

    init(
        id: UUID = UUID(),
        objectiveID: String?,
        runID: UUID? = nil,
        digest: String,
        actionKind: String,
        targetSummary: String,
        riskSummary: String,
        requestedAt: Date = Date(),
        decidedAt: Date? = nil,
        approved: Bool? = nil
    ) {
        self.id = id
        self.objectiveID = objectiveID
        self.runID = runID
        self.digest = digest
        self.actionKind = actionKind
        self.targetSummary = targetSummary
        self.riskSummary = riskSummary
        self.requestedAt = requestedAt
        self.decidedAt = decidedAt
        self.approved = approved
    }
}

struct ActionEvidence: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let actionID: String
    let objectiveID: String?
    let outcome: String
    let redactedSummary: String
    let targetSummary: String
    let recordedAt: Date
    let artifactReference: String?

    init(
        id: UUID = UUID(),
        actionID: String,
        objectiveID: String?,
        outcome: String,
        redactedSummary: String,
        targetSummary: String,
        recordedAt: Date = Date(),
        artifactReference: String? = nil
    ) {
        self.id = id
        self.actionID = actionID
        self.objectiveID = objectiveID
        self.outcome = outcome
        self.redactedSummary = redactedSummary
        self.targetSummary = targetSummary
        self.recordedAt = recordedAt
        self.artifactReference = artifactReference
    }
}

struct SessionSummary: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let objectiveID: String
    let startedAt: Date
    let endedAt: Date?
    let summary: String
    let nextStep: String?

    init(
        id: String,
        objectiveID: String,
        startedAt: Date,
        endedAt: Date? = nil,
        summary: String,
        nextStep: String? = nil
    ) {
        self.id = id
        self.objectiveID = objectiveID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.summary = summary
        self.nextStep = nextStep
    }
}
