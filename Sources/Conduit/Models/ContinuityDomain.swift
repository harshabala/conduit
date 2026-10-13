import Foundation

enum ContinuityRecordKind: String, Codable, CaseIterable, Sendable {
    case objective
    case continuityEvent = "continuity_event"
    case contextSnapshot = "context_snapshot"
    case engineRun = "engine_run"
    case approvalRecord = "approval_record"
    case actionEvidence = "action_evidence"
    case sessionSummary = "session_summary"
    case actionRecord = "action_record"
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
    let expiresAt: Date
    let pinned: Bool
    let isExcluded: Bool
    let secureFieldActive: Bool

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
        expiresAt: Date? = nil,
        pinned: Bool = false,
        isExcluded: Bool = false,
        secureFieldActive: Bool = false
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
        let policyExpiration = Self.defaultExpiration(capturedAt: capturedAt, sensitivity: sensitivity)
        self.expiresAt = pinned ? (expiresAt ?? policyExpiration) : min(expiresAt ?? policyExpiration, policyExpiration)
        self.pinned = pinned
        self.isExcluded = isExcluded
        self.secureFieldActive = secureFieldActive
    }

    private enum CodingKeys: String, CodingKey {
        case id, objectiveID, capturedAt, source, sensitivity
        case appBundleID, appName, normalizedWindowTitle, snippet, expiresAt, pinned
        case isExcluded, secureFieldActive
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decode(UUID.self, forKey: .id),
            objectiveID: try values.decodeIfPresent(String.self, forKey: .objectiveID),
            capturedAt: try values.decode(Date.self, forKey: .capturedAt),
            source: try values.decode(ContinuitySource.self, forKey: .source),
            sensitivity: try values.decode(ContextSensitivity.self, forKey: .sensitivity),
            appBundleID: try values.decodeIfPresent(String.self, forKey: .appBundleID),
            appName: try values.decodeIfPresent(String.self, forKey: .appName),
            normalizedWindowTitle: try values.decodeIfPresent(String.self, forKey: .normalizedWindowTitle),
            snippet: try values.decodeIfPresent(String.self, forKey: .snippet),
            expiresAt: try values.decodeIfPresent(Date.self, forKey: .expiresAt),
            pinned: try values.decodeIfPresent(Bool.self, forKey: .pinned) ?? false,
            isExcluded: try values.decodeIfPresent(Bool.self, forKey: .isExcluded) ?? false,
            secureFieldActive: try values.decodeIfPresent(Bool.self, forKey: .secureFieldActive) ?? false
        )
    }

    private static func defaultExpiration(capturedAt: Date, sensitivity: ContextSensitivity) -> Date {
        let retention: TimeInterval = sensitivity == .metadataOnly
            ? 30 * 24 * 60 * 60
            : 7 * 24 * 60 * 60
        return capturedAt.addingTimeInterval(retention)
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

enum EngineCancellationStatus: String, Codable, CaseIterable, Sendable {
    case confirmedStopped = "confirmed_stopped"
    case alreadyExited = "already_exited"
    case pending
    case terminationFailed = "termination_failed"
    case notFound = "not_found"
}

struct EngineRunCancellationResult: Codable, Equatable, Sendable {
    let status: EngineCancellationStatus
    let confirmed: Bool
    let retryable: Bool
    let message: String

    init(status: EngineCancellationStatus, confirmed: Bool, retryable: Bool, message: String) {
        self.status = status
        self.confirmed = confirmed
        self.retryable = retryable
        self.message = message
    }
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
    let cancellationResult: EngineRunCancellationResult?

    init(
        id: UUID = UUID(),
        objectiveID: String?,
        runID: UUID,
        engineID: String,
        status: EngineRunRecordStatus,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        contextDigest: String,
        failureMessage: String? = nil,
        cancellationResult: EngineRunCancellationResult? = nil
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
        self.cancellationResult = cancellationResult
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
