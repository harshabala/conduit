import Foundation

struct Message: Identifiable, Equatable {
    let id: UUID
    let role: MessageRole
    var parts: [MessagePart]
    let timestamp: Date
    var toolCalls: [ToolCall]
    var citations: [Citation]

    init(id: UUID = UUID(), role: MessageRole, parts: [MessagePart] = [], toolCalls: [ToolCall] = [], citations: [Citation] = []) {
        self.id = id
        self.role = role
        self.parts = parts.isEmpty ? [.text("")] : parts
        self.timestamp = Date()
        self.toolCalls = toolCalls
        self.citations = citations
    }

    static func == (lhs: Message, rhs: Message) -> Bool {
        lhs.id == rhs.id && lhs.role == rhs.role && lhs.parts == rhs.parts && lhs.toolCalls == rhs.toolCalls
    }
}

enum MessageRole: String, Codable, Equatable {
    case user
    case assistant
    case system
}

enum MessagePart: Equatable {
    case text(String)
    case image(Data, String)
    case file(Attachment)
}

struct Attachment: Equatable {
    let url: URL
    let name: String
    let type: AttachmentType
}

enum AttachmentType: String, Codable {
    case file
    case image
    case pdf
}

struct Citation: Identifiable, Equatable, Codable {
    let id: UUID
    let source: String
    let url: URL?
    let snippet: String
}