import Foundation

enum Intent: String, CaseIterable {
    case question
    case fileTask = "file_task"
    case driveTask = "drive_task"
    case gmailTask = "gmail_task"
    case calendarTask = "calendar_task"
    case research
    case workflow
    case general
}

struct UserInput {
    let text: String
    let attachments: [Attachment]
    let workspaceId: UUID?
    let timestamp: Date

    init(text: String, attachments: [Attachment] = [], workspaceId: UUID? = nil) {
        self.text = text
        self.attachments = attachments
        self.workspaceId = workspaceId
        self.timestamp = Date()
    }
}