import AppKit
import Combine
import ConduitCore
import CoreImage
import CoreMedia
import ScreenCaptureKit

/// Opt-in ScreenCaptureKit fallback. Accessibility/focus context remains the
/// first signal; screenshots are kept local and are never sent to a model by
/// this controller.
final class WorkJournalCaptureController: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    @Published private(set) var state: JournalCaptureState = .off
    @Published private(set) var lastGapReason: JournalGapReason?

    private let store: WorkJournalStore
    private let focusProvider: () -> FocusedAppContext
    private let sessionIDProvider: () -> String
    private let objectiveIDProvider: () -> String?
    private let outputQueue = DispatchQueue(label: "ai.conduit.journal.capture", qos: .utility)
    private let ciContext = CIContext(options: nil)

    private var stream: SCStream?
    private var targetBundleID: String?
    private var lastGapAt: Date?
    private var lastGap: JournalGapReason?

    init(
        store: WorkJournalStore = WorkJournalStore(),
        focusProvider: @escaping () -> FocusedAppContext = { .empty },
        sessionIDProvider: @escaping () -> String = { "" },
        objectiveIDProvider: @escaping () -> String? = { nil }
    ) {
        self.store = store
        self.focusProvider = focusProvider
        self.sessionIDProvider = sessionIDProvider
        self.objectiveIDProvider = objectiveIDProvider
        super.init()
    }

    func enable() {
        guard state == .off || state == .ended || state == .unavailable else { return }
        state = (try? WorkJournalPolicy.transition(state, command: .enable)) ?? .armed
        Task { [weak self] in
            await self?.configureAndStart()
        }
    }

    func pause() {
        guard state == .capturing else { return }
        state = (try? WorkJournalPolicy.transition(state, command: .pause)) ?? .paused
        Task { [weak self] in await self?.stopStream() }
    }

    func resume() {
        guard state == .paused else { return }
        state = (try? WorkJournalPolicy.transition(state, command: .resume)) ?? .capturing
        Task { [weak self] in await self?.configureAndStart(reuseState: true) }
    }

    func end() {
        guard state == .armed || state == .capturing || state == .paused else { return }
        state = (try? WorkJournalPolicy.transition(state, command: .end)) ?? .ended
        Task { [weak self] in await self?.stopStream() }
    }

    func disable() {
        guard state != .capturing else { return }
        state = (try? WorkJournalPolicy.transition(state, command: .disable)) ?? .off
        Task { [weak self] in await self?.stopStream() }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              CMSampleBufferIsValid(sampleBuffer),
              let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let image = ciContext.createCGImage(CIImage(cvImageBuffer: imageBuffer), from: CIImage(cvImageBuffer: imageBuffer).extent),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            return
        }
        Task { [weak self] in
            await self?.persistFrame(png)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        guard self.stream === stream else { return }
        self.stream = nil
        if state == .capturing {
            state = .unavailable
            recordGap(.screenRecordingUnavailable, summary: "Screen capture stopped")
        }
    }

    private func configureAndStart(reuseState: Bool = false) async {
        do {
            let context = focusProvider()
            guard !context.bundleID.isEmpty else {
                recordGap(.accessibilityUnavailable, summary: "No focused app is available")
                if !reuseState { state = .armed }
                return
            }
            if case let .gap(reason) = WorkJournalPolicy.frameDecision(
                JournalCaptureContext(
                    state: .capturing,
                    isExcluded: context.isExcluded,
                    secureFieldActive: context.secureFieldActive,
                    axTrusted: context.axTrusted,
                    screenRecordingAuthorized: true,
                    targetBundleMatchesFocus: true
                )
            ) {
                recordGap(reason, summary: gapSummary(reason))
                if !reuseState { state = .armed }
                return
            }

            let content = try await shareableContent()
            guard let window = content.windows.first(where: {
                $0.isOnScreen && $0.windowLayer == 0 && $0.owningApplication?.bundleIdentifier == context.bundleID
            }) else {
                recordGap(.targetChanged, summary: "Focused app window is unavailable")
                if !reuseState { state = .armed }
                return
            }

            await stopStream()
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let configuration = SCStreamConfiguration()
            configuration.width = max(Int(window.frame.width * 2), 2)
            configuration.height = max(Int(window.frame.height * 2), 2)
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            configuration.queueDepth = 3
            configuration.capturesAudio = false

            let newStream = SCStream(filter: filter, configuration: configuration, delegate: self)
            try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
            try await newStream.startCapture()
            stream = newStream
            targetBundleID = context.bundleID
            state = .capturing
        } catch {
            state = .unavailable
            recordGap(.screenRecordingUnavailable, summary: "Screen recording permission is unavailable")
        }
    }

    private func stopStream() async {
        guard let stream else { return }
        try? await stream.stopCapture()
        self.stream = nil
        self.targetBundleID = nil
    }

    private func shareableContent() async throws -> SCShareableContent {
        try await withCheckedThrowingContinuation { continuation in
            SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, error in
                if let content {
                    continuation.resume(returning: content)
                } else {
                    continuation.resume(throwing: error ?? CaptureError.noShareableContent)
                }
            }
        }
    }

    private func persistFrame(_ png: Data) async {
        let context = focusProvider()
        let targetMatches = targetBundleID == nil || targetBundleID == context.bundleID
        let captureContext = JournalCaptureContext(
            state: state,
            isExcluded: context.isExcluded,
            secureFieldActive: context.secureFieldActive,
            axTrusted: context.axTrusted,
            screenRecordingAuthorized: true,
            targetBundleMatchesFocus: targetMatches
        )
        switch WorkJournalPolicy.frameDecision(captureContext) {
        case .capture:
            let event = JournalEvent(
                source: .screenCapture,
                kind: .screenshot,
                sessionID: sessionIDProvider(),
                objectiveID: objectiveIDProvider(),
                appName: context.appName,
                summary: "Local screen frame captured"
            )
            do {
                _ = try await store.append(event, frameData: png)
            } catch {
                recordGap(.screenRecordingUnavailable, summary: "Local frame storage is unavailable")
            }
        case let .gap(reason):
            recordGap(reason, summary: gapSummary(reason))
        }
    }

    private func recordGap(_ reason: JournalGapReason, summary: String) {
        let now = Date()
        if lastGap == reason, let lastGapAt, now.timeIntervalSince(lastGapAt) < 5 {
            return
        }
        lastGap = reason
        lastGapAt = now
        lastGapReason = reason
        let event = JournalEvent.gap(
            at: now,
            source: .screenCapture,
            reason: reason,
            sessionID: sessionIDProvider(),
            objectiveID: objectiveIDProvider(),
            appName: focusProvider().appName,
            summary: summary
        )
        Task { [store] in
            try? await store.append(event)
        }
    }

    private func gapSummary(_ reason: JournalGapReason) -> String {
        switch reason {
        case .secureField: return "Capture paused while a secure field is focused"
        case .excludedApp: return "Capture skipped for an excluded app"
        case .paused: return "Capture paused by the user"
        case .tccDialog: return "Capture skipped while a privacy dialog is visible"
        case .targetChanged: return "Capture skipped while the focused app changed"
        case .accessibilityUnavailable: return "Accessibility context is unavailable"
        case .screenRecordingUnavailable: return "Screen Recording permission is unavailable"
        case .dayflowUnavailable: return "Dayflow is unavailable"
        case .malformedSource: return "Journal source returned malformed data"
        case .notCapturing: return "Capture is not active"
        }
    }
}

private enum CaptureError: Error {
    case noShareableContent
}
