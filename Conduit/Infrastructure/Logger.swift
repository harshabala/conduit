import Foundation
import os

struct Logger {
    private let logger: os.Logger
    
    init(subsystem: String = "ai.conduit.app", category: String = "general") {
        self.logger = os.Logger(subsystem: subsystem, category: category)
    }
    
    func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
    }
    
    func debug(_ message: String) {
        logger.debug("\(message, privacy: .public)")
    }
    
    func warning(_ message: String) {
        logger.warning("\(message, privacy: .public)")
    }
    
    func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
    }
    
    func error(_ error: Error) {
        logger.error("\(error.localizedDescription, privacy: .public)")
    }
}

extension Logger {
    static let app = Logger(category: "app")
    static let network = Logger(category: "network")
    static let orchestrator = Logger(category: "orchestrator")
    static let tools = Logger(category: "tools")
    static let memory = Logger(category: "memory")
    static let context = Logger(category: "context")
    static let safety = Logger(category: "safety")
}
