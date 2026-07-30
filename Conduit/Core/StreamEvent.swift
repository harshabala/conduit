import Foundation

enum StreamEvent: Equatable {
    case token(String)
    case toolCall(ToolCall)
    case toolResult(UUID, ToolOutput)
    case thinking(String)
    case confirmationRequired(ToolCall, reason: String)
    case blocked(ToolCall, reason: String)
    case done
    case error(AppError)
}

enum AppError: Error, Equatable {
    case auth(AuthError)
    case network(NetworkError)
    case file(FileError)
    case gemini(GeminiError)
    case memory(MemoryError)
    case tool(ToolError)
}

enum AuthError: Error, Equatable {
    case notAuthenticated
    case tokenExpired
    case insufficientScopes
}

enum NetworkError: Error, Equatable {
    case connectionFailed
    case timeout
    case rateLimited
    case serverError(Int)
}

enum FileError: Error, Equatable {
    case notFound
    case accessDenied
    case readError
    case writeError
}

enum GeminiError: Error, Equatable {
    case invalidRequest
    case quotaExceeded
    case rateLimited
    case modelError(String)
    case embeddingFailed
}

enum MemoryError: Error, Equatable {
    case storageFailed
    case embeddingFailed
    case notFound
}

enum ToolError: Error, Equatable {
    case toolNotFound
    case executionFailed(String)
    case timeout
    case userCancelled
}
