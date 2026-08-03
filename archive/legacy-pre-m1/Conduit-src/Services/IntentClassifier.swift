import Foundation

actor IntentClassifier {
    private let keywords: [Intent: Set<String>] = [
        .fileTask: ["file", "folder", "directory", "read", "write", "create", "delete", "rename", "move", "organize"],
        .driveTask: ["drive", "google drive", "docs", "sheets", "slides"],
        .gmailTask: ["email", "gmail", "message", "inbox", "send"],
        .calendarTask: ["calendar", "meeting", "event", "schedule"],
        .research: ["search", "find", "look up", "research", "what is", "who is", "when", "where"],
        .workflow: ["organize", "process", "workflow", "automate", "batch"]
    ]

    func classify(_ input: UserInput) -> Intent {
        let lowercased = input.text.lowercased()
        
        var scores: [Intent: Int] = [:]
        for (intent, keywords) in keywords {
            scores[intent] = keywords.filter { lowercased.contains($0) }.count
        }

        if let best = scores.max(by: { $0.value < $1.value }), best.value > 0 {
            return best.key
        }

        return .general
    }
}