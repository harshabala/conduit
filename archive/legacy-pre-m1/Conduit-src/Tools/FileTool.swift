import Foundation
import AppKit

class FileTool: Tool {
    let name = "file"
    let description = "Read, write, and organize files on the local filesystem"
    let parameters: [ToolParameter] = [
        ToolParameter(name: "action", type: "string", description: "Action to perform: read, write, list, search, organize", required: true),
        ToolParameter(name: "path", type: "string", description: "File or folder path", required: true),
        ToolParameter(name: "content", type: "string", description: "Content to write (for write action)", required: false),
        ToolParameter(name: "pattern", type: "string", description: "Search pattern (for search action)", required: false)
    ]
    
    var requiresConfirmation: Bool { false }

    func execute(input: ToolInput, workspaceId: UUID?) async throws -> ToolOutput {
        let action = extractString(input.arguments["action"]) ?? ""
        let path = extractString(input.arguments["path"]) ?? ""
        let content = extractString(input.arguments["content"])
        let pattern = extractString(input.arguments["pattern"])

        switch action.lowercased() {
        case "read":
            return await readFile(path: path)
        case "write":
            return await writeFile(path: path, content: content ?? "")
        case "list":
            return await listDirectory(path: path)
        case "search":
            return await searchFiles(path: path, pattern: pattern ?? "")
        case "organize":
            return await organizeFolder(path: path)
        default:
            return .failure(toolName: name, error: "Unknown action: \(action)")
        }
    }

    private func readFile(path: String) async -> ToolOutput {
        let url = URL(fileURLWithPath: path)
        
        guard FileManager.default.fileExists(atPath: path) else {
            return .failure(toolName: name, error: "File not found: \(path)")
        }

        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            let truncated = content.prefix(50_000)
            return .success(toolName: name, result: .string(String(truncated)))
        } catch {
            return .failure(toolName: name, error: "Failed to read file: \(error.localizedDescription)")
        }
    }

    private func writeFile(path: String, content: String) async -> ToolOutput {
        let url = URL(fileURLWithPath: path)
        
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            return .success(toolName: name, result: .string("File written successfully"))
        } catch {
            return .failure(toolName: name, error: "Failed to write file: \(error.localizedDescription)")
        }
    }

    private func listDirectory(path: String) async -> ToolOutput {
        let url = URL(fileURLWithPath: path)
        
        guard FileManager.default.fileExists(atPath: path) else {
            return .failure(toolName: name, error: "Directory not found: \(path)")
        }

        do {
            let contents = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey])
            let items = contents.map { item -> [String: JSONValue] in
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                return [
                    "name": .string(item.lastPathComponent),
                    "type": .string(isDir ? "directory" : "file"),
                    "path": .string(item.path)
                ]
            }
            return .success(toolName: name, result: .array(items.map { .object($0) }))
        } catch {
            return .failure(toolName: name, error: "Failed to list directory: \(error.localizedDescription)")
        }
    }

    private func searchFiles(path: String, pattern: String) async -> ToolOutput {
        guard !pattern.isEmpty else {
            return .failure(toolName: name, error: "Search pattern is required")
        }

        var results: [[String: JSONValue]] = []
        guard let enumerator = FileManager.default.enumerator(atPath: path) else {
            return .failure(toolName: name, error: "Cannot access directory: \(path)")
        }
        
        while let file = enumerator.nextObject() as? String {
            if file.lowercased().contains(pattern.lowercased()) {
                results.append([
                    "name": .string(file),
                    "path": .string((path as NSString).appendingPathComponent(file))
                ])
            }
        }

        return .success(toolName: name, result: .array(results.map { .object($0) }))
    }

    private func organizeFolder(path: String) async -> ToolOutput {
        let url = URL(fileURLWithPath: path)
        
        guard FileManager.default.fileExists(atPath: path) else {
            return .failure(toolName: name, error: "Directory not found: \(path)")
        }

        do {
            let contents = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey])
            
            var organized: [String: [String]] = [:]
            
            for item in contents {
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                guard !isDir else { continue }
                
                let ext = item.pathExtension.lowercased()
                let category: String
                
                switch ext {
                case "pdf", "doc", "docx", "txt", "rtf":
                    category = "Documents"
                case "jpg", "jpeg", "png", "gif", "webp", "heic":
                    category = "Images"
                case "mp3", "wav", "m4a", "aac":
                    category = "Audio"
                case "mp4", "mov", "avi", "mkv":
                    category = "Video"
                case "zip", "tar", "gz", "rar":
                    category = "Archives"
                case "swift", "py", "js", "ts", "java", "rb", "go":
                    category = "Code"
                default:
                    category = "Other"
                }
                
                if organized[category] == nil {
                    organized[category] = []
                }
                organized[category]?.append(item.lastPathComponent)
            }
            
            for (category, _) in organized {
                let categoryDir = url.appendingPathComponent(category)
                try? FileManager.default.createDirectory(at: categoryDir, withIntermediateDirectories: true)
            }
            
            return .success(toolName: name, result: .string("Organized into \(organized.count) categories"))
        } catch {
            return .failure(toolName: name, error: "Failed to organize: \(error.localizedDescription)")
        }
    }

    private func extractString(_ value: JSONValue?) -> String? {
        if case .string(let str) = value {
            return str
        }
        return nil
    }
}