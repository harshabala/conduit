import AppKit
import Combine
import ConduitCore
import CoreImage
import CoreMedia
import CoreGraphics
import ScreenCaptureKit

/// Opt-in ScreenCaptureKit fallback. Accessibility/focus context remains the
/// first signal; screenshots are kept local and are never sent to a model by
/// this controller.
final class WorkJournalCaptureController: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    @Published private(set) var state: JournalCaptureState = .off
    @Published private(set) var lastGapReason: JournalGapReason?
    var onEvent: ((JournalEvent) -> Void)?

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
    private var lifecycleGeneration: UInt64 = 0
    private var startTask: Task<Void, Never>?
    private var stopTask: Task<Void, Never>?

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
        let generation = beginLifecycle()
        state = (try? WorkJournalPolicy.transition(state, command: .enable)) ?? .armed
        startTask = Task { [weak self] in
            await self?.configureAndStart(generation: generation)
        }
    }

    func pause() {
        guard state == .capturing else { return }
        let generation = beginLifecycle()
        state = (try? WorkJournalPolicy.transition(state, command: .pause)) ?? .paused
        stopTask = Task { [weak self] in await self?.stopStream(generation: generation) }
    }

    func resume() {
        guard state == .paused else { return }
        let generation = beginLifecycle()
        state = (try? WorkJournalPolicy.transition(state, command: .resume)) ?? .capturing
        startTask = Task { [weak self] in
            await self?.configureAndStart(generation: generation)
        }
    }

    func end() {
        guard state == .armed || state == .capturing || state == .paused else { return }
        let generation = beginLifecycle()
        state = (try? WorkJournalPolicy.transition(state, command: .end)) ?? .ended
        stopTask = Task { [weak self] in await self?.stopStream(generation: generation) }
    }

    func disable() {
        guard state != .capturing else { return }
        let generation = beginLifecycle()
        state = (try? WorkJournalPolicy.transition(state, command: .disable)) ?? .off
        stopTask = Task { [weak self] in await self?.stopStream(generation: generation) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              CMSampleBufferIsValid(sampleBuffer),
              let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let image = ciContext.createCGImage(CIImage(cvImageBuffer: imageBuffer), from: CIImage(cvImageBuffer: imageBuffer).extent),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            return
        }
        let generation = lifecycleGeneration
        let expectedTargetBundleID = targetBundleID
        let sessionID = sessionIDProvider()
        let objectiveID = objectiveIDProvider()
        Task { [weak self] in
            await self?.persistFrame(
                png,
                generation: generation,
                expectedTargetBundleID: expectedTargetBundleID,
                sessionID: sessionID,
                objectiveID: objectiveID
            )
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

    private func configureAndStart(generation: UInt64) async {
        do {
            guard isCurrent(generation) else { return }
            let context = focusProvider()
            let screenRecordingAuthorized = CGPreflightScreenCaptureAccess()
            guard !context.bundleID.isEmpty else {
                recordGap(.accessibilityUnavailable, summary: "No focused app is available", generation: generation)
                markStartUnavailable()
                return
            }
            guard isCurrent(generation) else { return }
            if case let .gap(reason) = WorkJournalPolicy.frameDecision(
                JournalCaptureContext(
                    state: .capturing,
                    isExcluded: context.isExcluded,
                    secureFieldActive: context.secureFieldActive,
                    axTrusted: context.axTrusted,
                    screenRecordingAuthorized: screenRecordingAuthorized,
                    isTCCDialog: context.isTCCDialog,
                    targetBundleMatchesFocus: true
                )
            ) {
                recordGap(reason, summary: gapSummary(reason), generation: generation)
                markStartUnavailable()
                return
            }

            let content = try await shareableContent()
            guard isCurrent(generation) else { return }
            guard let window = content.windows.first(where: {
                $0.isOnScreen && $0.windowLayer == 0 && $0.owningApplication?.bundleIdentifier == context.bundleID
            }) else {
                recordGap(.targetChanged, summary: "Focused app window is unavailable", generation: generation)
                markStartUnavailable()
                return
            }

            await stopStream()
            guard isCurrent(generation) else { return }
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
            guard isCurrent(generation) else {
                try? await newStream.stopCapture()
                return
            }
            stream = newStream
            targetBundleID = context.bundleID
            state = .capturing
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent(generation) else { return }
            state = .unavailable
            recordGap(
                .screenRecordingUnavailable,
                summary: "Screen recording permission is unavailable",
                generation: generation
            )
        }
    }

    private func markStartUnavailable() {
        // A failed start has no live stream to resume. Keep the UI truthful
        // and expose the explicit retry path for both first enable and resume.
        state = .unavailable
    }

    private func stopStream(generation: UInt64? = nil) async {
        if let generation,
           !isCurrent(generation),
           state != .paused,
           state != .ended,
           state != .off {
            return
        }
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

    private func persistFrame(
        _ png: Data,
        generation: UInt64,
        expectedTargetBundleID: String?,
        sessionID: String,
        objectiveID: String?
    ) async {
        guard isCurrent(generation), state == .capturing else { return }
        let context = focusProvider()
        let targetMatches = expectedTargetBundleID == nil || expectedTargetBundleID == context.bundleID
        let screenRecordingAuthorized = CGPreflightScreenCaptureAccess()
        let captureContext = JournalCaptureContext(
            state: state,
            isExcluded: context.isExcluded,
            secureFieldActive: context.secureFieldActive,
            axTrusted: context.axTrusted,
            screenRecordingAuthorized: screenRecordingAuthorized,
            isTCCDialog: context.isTCCDialog,
            targetBundleMatchesFocus: targetMatches
        )
        switch WorkJournalPolicy.frameDecision(captureContext) {
        case .capture:
            guard isCurrent(generation), state == .capturing else { return }
            let event = JournalEvent(
                source: .screenCapture,
                kind: .screenshot,
                sessionID: sessionID,
                objectiveID: objectiveID,
                appName: context.appName,
                summary: "Local screen frame captured"
            )
            do {
                let stored = try await store.append(event, frameData: png)
                guard isCurrent(generation) else { return }
                onEvent?(stored)
            } catch {
                recordGap(
                    .screenRecordingUnavailable,
                    summary: "Local frame storage is unavailable",
                    generation: generation
                )
            }
        case let .gap(reason):
            recordGap(reason, summary: gapSummary(reason), generation: generation)
        }
    }

    private func recordGap(_ reason: JournalGapReason, summary: String, generation: UInt64? = nil) {
        if let generation, !isCurrent(generation) { return }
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
        Task { [store, weak self] in
            if let generation, let self, !self.isCurrent(generation) { return }
            if let stored = try? await store.append(event) {
                if let generation, let self, !self.isCurrent(generation) { return }
                self?.onEvent?(stored)
            }
        }
    }

    private func beginLifecycle() -> UInt64 {
        lifecycleGeneration &+= 1
        startTask?.cancel()
        stopTask?.cancel()
        return lifecycleGeneration
    }

    private func isCurrent(_ generation: UInt64) -> Bool {
        !Task.isCancelled && lifecycleGeneration == generation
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
