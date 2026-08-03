import Foundation
import Network

actor OfflineService {
    enum ConnectionState {
        case online
        case offline
        case degraded(reason: String)
    }
    
    private(set) var connectionState: ConnectionState = .online
    private var pendingOperations: [PendingOperation] = []
    private var networkMonitor: NWPathMonitor?
    private let monitorQueue = DispatchQueue(label: "com.conduit.networkmonitor")
    
    struct PendingOperation: Identifiable {
        let id: UUID
        let operationType: String
        let payload: Data
        let createdAt: Date
        var retryCount: Int = 0
    }
    
    func startMonitoring() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            Task { [weak self] in
                await self?.handlePathUpdate(path)
            }
        }
        monitor.start(queue: monitorQueue)
        self.networkMonitor = monitor
    }
    
    func stopMonitoring() {
        networkMonitor?.cancel()
        networkMonitor = nil
    }
    
    private func handlePathUpdate(_ path: NWPath) {
        switch path.status {
        case .satisfied:
            if case .offline = connectionState {
                connectionState = .online
                Task {
                    await replayPendingOperations()
                }
            } else if case .degraded = connectionState {
                connectionState = .online
            }
        case .unsatisfied:
            connectionState = .offline
        case .requiresConnection:
            connectionState = .degraded(reason: "Connection required")
        @unknown default:
            connectionState = .degraded(reason: "Unknown network status")
        }
    }
    
    func handleOffline<T>(operation: () async throws -> T, fallback: () -> T) async throws -> OfflineResult<T> {
        if case .offline = connectionState {
            return .offline(fallback())
        }
        
        do {
            let result = try await operation()
            return .online(result)
        } catch {
            if case .degraded = connectionState {
                return .offline(fallback())
            }
            throw error
        }
    }
    
    func queueForLater(operationType: String, payload: Data) {
        let operation = PendingOperation(
            id: UUID(),
            operationType: operationType,
            payload: payload,
            createdAt: Date()
        )
        pendingOperations.append(operation)
    }
    
    func replayPendingOperations() async {
        guard !pendingOperations.isEmpty else { return }
        
        let operations = pendingOperations
        pendingOperations.removeAll()
        
        for operation in operations {
            do {
                try await replayOperation(operation)
            } catch is CancellationError {
                break
            } catch {
                if operation.retryCount < 3 {
                    var updated = operation
                    updated.retryCount += 1
                    pendingOperations.append(updated)
                }
            }
        }
    }
    
    private func replayOperation(_ operation: PendingOperation) async throws {
        let delay = pow(2.0, Double(operation.retryCount))
        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
    }
    
    func getPendingCount() -> Int {
        return pendingOperations.count
    }
    
    func clearPendingOperations() {
        pendingOperations.removeAll()
    }

    #if DEBUG
    /// Test-only hook: force the connection state without a real network
    /// transition. Allows unit tests to exercise offline-path branches.
    func setConnectionState(_ state: ConnectionState) {
        self.connectionState = state
    }
    #endif
}

enum OfflineResult<T> {
    case online(T)
    case offline(T)
    case queued
}