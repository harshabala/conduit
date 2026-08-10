import Foundation

public enum JournalPolicyError: Error, Equatable, Sendable {
    case invalidTransition(from: JournalCaptureState, command: JournalCaptureCommand)
}

public enum JournalCaptureDecision: Equatable, Sendable {
    case capture
    case gap(JournalGapReason)
}

public struct JournalCaptureContext: Equatable, Sendable {
    public let state: JournalCaptureState
    public let isExcluded: Bool
    public let secureFieldActive: Bool
    public let axTrusted: Bool
    public let screenRecordingAuthorized: Bool
    public let isTCCDialog: Bool
    public let targetBundleMatchesFocus: Bool

    public init(
        state: JournalCaptureState,
        isExcluded: Bool = false,
        secureFieldActive: Bool = false,
        axTrusted: Bool = true,
        screenRecordingAuthorized: Bool = true,
        isTCCDialog: Bool = false,
        targetBundleMatchesFocus: Bool = true
    ) {
        self.state = state
        self.isExcluded = isExcluded
        self.secureFieldActive = secureFieldActive
        self.axTrusted = axTrusted
        self.screenRecordingAuthorized = screenRecordingAuthorized
        self.isTCCDialog = isTCCDialog
        self.targetBundleMatchesFocus = targetBundleMatchesFocus
    }
}

public enum WorkJournalPolicy {
    public static func transition(
        _ state: JournalCaptureState,
        command: JournalCaptureCommand
    ) throws -> JournalCaptureState {
        switch (command) {
        case .enable:
            guard state == .off || state == .ended || state == .unavailable else {
                throw JournalPolicyError.invalidTransition(from: state, command: command)
            }
            return .armed
        case .start:
            guard state == .armed || state == .paused else {
                throw JournalPolicyError.invalidTransition(from: state, command: command)
            }
            return .capturing
        case .pause:
            guard state == .capturing else {
                throw JournalPolicyError.invalidTransition(from: state, command: command)
            }
            return .paused
        case .resume:
            guard state == .paused else {
                throw JournalPolicyError.invalidTransition(from: state, command: command)
            }
            return .capturing
        case .end:
            guard state == .armed || state == .capturing || state == .paused else {
                throw JournalPolicyError.invalidTransition(from: state, command: command)
            }
            return .ended
        case .disable:
            guard state != .capturing else {
                throw JournalPolicyError.invalidTransition(from: state, command: command)
            }
            return .off
        case .unavailable:
            guard state == .armed || state == .capturing || state == .paused else {
                throw JournalPolicyError.invalidTransition(from: state, command: command)
            }
            return .unavailable
        }
    }

    public static func frameDecision(_ context: JournalCaptureContext) -> JournalCaptureDecision {
        switch context.state {
        case .paused:
            return .gap(.paused)
        case .capturing:
            break
        case .off, .armed, .ended, .unavailable:
            return .gap(.notCapturing)
        }
        if context.isTCCDialog { return .gap(.tccDialog) }
        if context.isExcluded { return .gap(.excludedApp) }
        if context.secureFieldActive { return .gap(.secureField) }
        if !context.axTrusted { return .gap(.accessibilityUnavailable) }
        if !context.screenRecordingAuthorized { return .gap(.screenRecordingUnavailable) }
        if !context.targetBundleMatchesFocus { return .gap(.targetChanged) }
        return .capture
    }
}
