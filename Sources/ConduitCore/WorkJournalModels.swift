import Foundation

public enum JournalCaptureState: String, Codable, Equatable, Sendable {
    case off
    case armed
    case capturing
    case paused
    case ended
    case unavailable
}

public enum JournalCaptureCommand: String, Codable, Equatable, Sendable {
    case enable
    case start
    case pause
    case resume
    case end
    case disable
    case unavailable
}

public enum JournalSource: String, Codable, Equatable, Sendable {
    case focus
    case conduit
    case dayflow
    case screenCapture = "screen_capture"
    case system
}

public enum JournalEventKind: String, Codable, Equatable, Sendable {
    case focus
    case activity
    case dayflow
    case screenshot
    case gap
    case system
}

public enum JournalGapReason: String, Codable, Equatable, Sendable {
    case notCapturing = "not_capturing"
    case paused
    case secureField = "secure_field"
    case excludedApp = "excluded_app"
    case accessibilityUnavailable = "accessibility_unavailable"
    case screenRecordingUnavailable = "screen_recording_unavailable"
    case tccDialog = "tcc_dialog"
    case dayflowUnavailable = "dayflow_unavailable"
    case malformedSource = "malformed_source"
    case targetChanged = "target_changed"
}

public struct JournalEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let at: Date
    public let source: JournalSource
    public let kind: JournalEventKind
    public let sessionID: String?
    public let objectiveID: String?
    public let appName: String?
    public let summary: String
    public let gapReason: JournalGapReason?
    public let frameRelativePath: String?

    public init(
        id: String = UUID().uuidString,
        at: Date = Date(),
        source: JournalSource,
        kind: JournalEventKind,
        sessionID: String? = nil,
        objectiveID: String? = nil,
        appName: String? = nil,
        summary: String,
        gapReason: JournalGapReason? = nil,
        frameRelativePath: String? = nil
    ) {
        let identifier = id
            .prefix(120)
            .map { character in
                character.isLetter || character.isNumber || character == "_" || character == "-"
                    ? character
                    : "_"
            }
        self.id = String(identifier.isEmpty ? "evt_\(UUID().uuidString)" : String(identifier))
        self.at = at
        self.source = source
        self.kind = kind
        self.sessionID = Self.safeField(sessionID, limit: 120)
        self.objectiveID = Self.safeField(objectiveID, limit: 120)
        self.appName = Self.safeField(appName, limit: 160)
        self.summary = String(ConduitLog.redact(summary.replacingOccurrences(of: "\0", with: "")).prefix(500))
        self.gapReason = gapReason
        self.frameRelativePath = Self.safeRelativePath(frameRelativePath)
    }

    public func withFrameRelativePath(_ path: String?) -> JournalEvent {
        JournalEvent(
            id: id,
            at: at,
            source: source,
            kind: kind,
            sessionID: sessionID,
            objectiveID: objectiveID,
            appName: appName,
            summary: summary,
            gapReason: gapReason,
            frameRelativePath: path
        )
    }

    public static func gap(
        at: Date = Date(),
        source: JournalSource,
        reason: JournalGapReason,
        sessionID: String? = nil,
        objectiveID: String? = nil,
        appName: String? = nil,
        summary: String
    ) -> JournalEvent {
        JournalEvent(
            at: at,
            source: source,
            kind: .gap,
            sessionID: sessionID,
            objectiveID: objectiveID,
            appName: appName,
            summary: summary,
            gapReason: reason
        )
    }

    private static func safeField(_ value: String?, limit: Int) -> String? {
        guard let value else { return nil }
        let cleaned = ConduitLog.redact(value.replacingOccurrences(of: "\0", with: ""))
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(limit))
    }

    private static func safeRelativePath(_ value: String?) -> String? {
        guard let value,
              !value.isEmpty,
              !value.hasPrefix("/"),
              !value.contains(".."),
              !value.contains("\\") else { return nil }
        return String(value.prefix(240))
    }
}
