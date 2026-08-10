import Foundation

/// The safe, structured projection of a Work objective/session that may be
/// written to a user's Obsidian vault.
public struct MemorySnapshotDraft: Codable, Equatable, Sendable {
    public let sessionID: String
    public let objectiveID: String
    public let startedAt: Date
    public let endedAt: Date?
    public let objectiveTitle: String
    public let desiredOutcome: String
    public let objectiveStatus: String
    public let planSteps: [MemoryPlanStep]
    public let sessionOutcome: String
    public let appNames: [String]

    public init(
        sessionID: String,
        objectiveID: String,
        startedAt: Date,
        endedAt: Date?,
        objectiveTitle: String,
        desiredOutcome: String,
        objectiveStatus: String,
        planSteps: [MemoryPlanStep],
        sessionOutcome: String,
        appNames: [String]
    ) {
        self.sessionID = sessionID
        self.objectiveID = objectiveID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.objectiveTitle = objectiveTitle
        self.desiredOutcome = desiredOutcome
        self.objectiveStatus = objectiveStatus
        self.planSteps = planSteps
        self.sessionOutcome = sessionOutcome
        self.appNames = appNames
    }
}

public struct MemoryPlanStep: Codable, Equatable, Sendable {
    public let description: String
    public let status: String

    public init(description: String, status: String) {
        self.description = description
        self.status = status
    }
}

/// A draft plus the save metadata assigned for one explicit export.
public struct MemorySnapshot: Codable, Equatable, Sendable {
    public let sessionID: String
    public let saveID: String
    public let objectiveID: String
    public let createdAt: Date
    public let startedAt: Date
    public let endedAt: Date?
    public let objectiveTitle: String
    public let desiredOutcome: String
    public let objectiveStatus: String
    public let planSteps: [MemoryPlanStep]
    public let sessionOutcome: String
    public let appNames: [String]

    public init(draft: MemorySnapshotDraft, saveID: String, createdAt: Date) {
        self.sessionID = draft.sessionID
        self.saveID = saveID
        self.objectiveID = draft.objectiveID
        self.createdAt = createdAt
        self.startedAt = draft.startedAt
        self.endedAt = draft.endedAt
        self.objectiveTitle = draft.objectiveTitle
        self.desiredOutcome = draft.desiredOutcome
        self.objectiveStatus = draft.objectiveStatus
        self.planSteps = draft.planSteps
        self.sessionOutcome = draft.sessionOutcome
        self.appNames = draft.appNames
    }
}
