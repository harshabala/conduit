import Foundation
import ConduitCore

final class SidecarExecutionEngine: ExecutionEngine, @unchecked Sendable {
    typealias StreamOperation = @Sendable (
        MessageRequestDTO,
        @Sendable (RuntimeSSEEvent) async -> Void
    ) async throws -> Void

    let id: String

    private let client: SidecarHTTPClient
    private let runCancellation: HermesRunCancellation?
    private let credentials: CredentialsDTO
    private let providerEngine: String?
    private let streamOperation: StreamOperation?
    private let run = SidecarExecutionRun()

    init(
        id: String,
        client: SidecarHTTPClient,
        hermesCancellation: HermesRunCancellation? = nil,
        credentials: CredentialsDTO,
        providerEngine: String? = nil,
        streamOperation: StreamOperation? = nil
    ) {
        self.id = id
        self.client = client
        self.runCancellation = hermesCancellation
        self.credentials = credentials
        self.providerEngine = providerEngine
        self.streamOperation = streamOperation
    }

    func readiness() async -> EngineReadiness {
        do {
            let health = try await client.health()
            guard health.status == "ok" else {
                return .unavailable("Runtime sidecar is not ready")
            }
            guard id == "hermes" else { return .ready }

            let status = try await client.superStatus()
            let readiness = HermesReadiness.fromStatus(
                installed: status.hermes?.installed,
                version: status.hermes?.version,
                detail: status.hermes?.detail
            )
            return readiness.isUsable ? .ready : .unavailable(readiness.detail)
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }

    func start(_ request: EngineRequest) -> AsyncStream<EngineEvent> {
        AsyncStream { continuation in
            let emitter = SidecarEngineEventEmitter(continuation: continuation)
            run.reserve(runID: request.runID)
            let sidecarRequest = sidecarRequest(from: request)

            let task = Task { [client, runCancellation, run, streamOperation] in
                await emitter.emit(.preparing)
                await emitter.emit(.thinking)

                var retainCancellation = false
                do {
                    let eventHandler: @Sendable (RuntimeSSEEvent) async -> Void = { event in
                        guard let engineEvent = Self.engineEvent(for: event) else { return }
                        await emitter.emit(engineEvent)
                    }
                    if let streamOperation {
                        try await streamOperation(sidecarRequest, eventHandler)
                    } else {
                        try await client.streamMessage(
                            request: sidecarRequest,
                            onEvent: eventHandler
                        )
                    }
                    await emitter.finish(interruptIfNonterminal: true)
                } catch is CancellationError {
                    retainCancellation = runCancellation != nil
                    await emitter.finish(interruptIfNonterminal: false)
                } catch let error as HermesExecutionTerminationError {
                    if run.isCancellationRequested() {
                        await emitter.finish(interruptIfNonterminal: false)
                        run.finish(retainingCancellation: true)
                        return
                    }
                    let cancellation = Self.cancellationResult(
                        from: error.result,
                        expectedRunID: request.runID
                    )
                    retainCancellation = !cancellation.isConfirmed
                    if cancellation.isConfirmed {
                        await emitter.emit(
                            .failed(
                                .provider(
                                    code: "hermes_execution",
                                    message: error.localizedDescription
                                )
                            )
                        )
                    } else {
                        await emitter.emit(.cancelling)
                    }
                    await emitter.finish(interruptIfNonterminal: false)
                } catch RuntimeClientError.interrupted {
                    retainCancellation = runCancellation != nil
                    if !run.isCancellationRequested() {
                        await emitter.emit(.failed(.interrupted))
                    }
                    await emitter.finish(interruptIfNonterminal: false)
                } catch let RuntimeClientError.runtime(code, message) {
                    retainCancellation = runCancellation != nil
                    if !run.isCancellationRequested() {
                        await emitter.emit(.failed(.provider(code: code, message: message)))
                    }
                    await emitter.finish(interruptIfNonterminal: false)
                } catch {
                    retainCancellation = runCancellation != nil
                    if !run.isCancellationRequested() {
                        await emitter.emit(.failed(Self.failure(for: error)))
                    }
                    await emitter.finish(interruptIfNonterminal: false)
                }

                run.finish(retainingCancellation: retainCancellation)
            }

            run.install(task: task)
            continuation.onTermination = { @Sendable [run] reason in
                if case .cancelled = reason {
                    run.requestTransportCancellation()
                }
            }
        }
    }

    func cancel(runID: UUID) async -> CancellationResult {
        guard run.matches(runID) else {
            return CancellationResult(
                status: .terminationFailed,
                message: "Cancellation confirmation did not match this run.",
                retryable: true
            )
        }

        guard let runCancellation else {
            return CancellationResult(
                status: .terminationFailed,
                message: "Provider cancellation could not be confirmed.",
                retryable: false
            )
        }

        run.markCancellationRequested()
        let result = await Self.resolveCancellation(
            using: runCancellation,
            expectedRunID: runID
        )
        if result.isConfirmed {
            await run.cancelTransport()
            run.finish(retainingCancellation: false)
        }
        return result
    }

    static func engineEvent(for event: RuntimeSSEEvent) -> EngineEvent? {
        switch event {
        case .assistantDelta(let text):
            return .contentDelta(text)
        case .assistantCompleted(let text):
            return .contentCompleted(text)
        case .runtimeError(let code, let message, let termination):
            guard termination == nil else { return nil }
            return .failed(.provider(code: code, message: message))
        case .done:
            return .completed
        case .malformed(let reason):
            return .failed(.malformedStream(reason))
        case .unknown:
            return nil
        }
    }

    static func cancellationResult(
        from dto: HermesCancellationResultDTO,
        expectedRunID: UUID? = nil
    ) -> CancellationResult {
        if let expectedRunID,
           dto.runID != expectedRunID.uuidString {
            return CancellationResult(
                status: .terminationFailed,
                message: "Cancellation confirmation did not match this run.",
                retryable: true
            )
        }

        let status: CancellationResult.Status
        switch dto.status {
        case "confirmed_stopped" where dto.confirmed:
            status = .confirmedStopped
        case "already_exited" where dto.confirmed:
            status = .alreadyExited
        case "pending" where !dto.confirmed:
            status = .pending
        case "not_found":
            status = .notFound
        default:
            status = .terminationFailed
        }
        return CancellationResult(
            status: status,
            message: dto.message,
            retryable: dto.retryable
        )
    }

    static func resolveCancellation(
        using cancellation: HermesRunCancellation,
        expectedRunID: UUID
    ) async -> CancellationResult {
        do {
            return cancellationResult(
                from: try await cancellation.cancelAndWait(),
                expectedRunID: expectedRunID
            )
        } catch {
            return CancellationResult(
                status: .terminationFailed,
                message: error.localizedDescription,
                retryable: true
            )
        }
    }

    static func cancelledEvent(for result: CancellationResult) -> EngineEvent? {
        result.isConfirmed ? .cancelled(result) : nil
    }

    private func sidecarRequest(from request: EngineRequest) -> MessageRequestDTO {
        MessageRequestDTO(
            protocolVersion: "1.0",
            sessionId: request.sessionID,
            objectiveId: request.objectiveID,
            identityId: request.identityID,
            messages: request.conversationTurns,
            credentials: credentials,
            engine: providerEngine,
            computerUse: request.requestedCapabilities.contains(.computerUse),
            runID: request.runID.uuidString
        )
    }

    private static func failure(for error: Error) -> EngineFailure {
        if let error = error as? RuntimeClientError {
            switch error {
            case .interrupted:
                return .interrupted
            case .runtime(let code, let message):
                return .provider(code: code, message: message)
            case .malformedStream(let reason):
                return .malformedStream(reason)
            case .streamFailed(let message):
                return .transport(message)
            default:
                return .transport(error.localizedDescription)
            }
        }
        return .transport(error.localizedDescription)
    }
}

extension CancellationResult {
    var sidecarStatus: String {
        switch status {
        case .confirmedStopped: return "confirmed_stopped"
        case .alreadyExited: return "already_exited"
        case .pending: return "pending"
        case .terminationFailed: return "termination_failed"
        case .notFound: return "not_found"
        }
    }
}

private actor SidecarEngineEventEmitter {
    private let continuation: AsyncStream<EngineEvent>.Continuation
    private var terminal = false

    init(continuation: AsyncStream<EngineEvent>.Continuation) {
        self.continuation = continuation
    }

    func emit(_ event: EngineEvent) {
        guard !terminal else { return }
        continuation.yield(event)
        terminal = event.isTerminal
    }

    func finish(interruptIfNonterminal: Bool) {
        if interruptIfNonterminal && !terminal {
            continuation.yield(.failed(.interrupted))
            terminal = true
        }
        continuation.finish()
    }
}

private final class SidecarExecutionRun: @unchecked Sendable {
    private let lock = NSLock()
    private var runID: UUID?
    private var task: Task<Void, Never>?
    private var cancellationRequested = false
    private var finished = false
    private var retainCancellation = false

    func matches(_ runID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return self.runID == runID
    }

    func reserve(runID: UUID) {
        lock.lock()
        self.runID = runID
        task = nil
        cancellationRequested = false
        finished = false
        retainCancellation = false
        lock.unlock()
    }

    func install(task: Task<Void, Never>) {
        lock.lock()
        self.task = task
        let shouldCancel = cancellationRequested
        lock.unlock()
        if shouldCancel {
            task.cancel()
        }
    }

    func acceptsCancellation(for runID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return self.runID == runID && (!finished || retainCancellation)
    }

    func requestTransportCancellation() {
        lock.lock()
        cancellationRequested = true
        let task = task
        lock.unlock()
        task?.cancel()
    }

    func markCancellationRequested() {
        lock.lock()
        cancellationRequested = true
        lock.unlock()
    }

    func isCancellationRequested() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancellationRequested
    }

    func cancelTransport() async {
        let task = taskForTransportCancellation()
        task?.cancel()
        await task?.value
    }

    private func taskForTransportCancellation() -> Task<Void, Never>? {
        lock.lock()
        cancellationRequested = true
        let task = task
        lock.unlock()
        return task
    }

    func finish(retainingCancellation: Bool) {
        lock.lock()
        finished = true
        retainCancellation = retainingCancellation
        task = nil
        lock.unlock()
    }
}
