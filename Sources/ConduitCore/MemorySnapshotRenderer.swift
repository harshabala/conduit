import Foundation

public enum MemorySnapshotRenderError: Error, Equatable, Sendable {
    case invalidIdentifier(String)
}

public protocol MemorySnapshotRendering {
    func render(_ snapshot: MemorySnapshot) throws -> String
}

public struct MemorySnapshotRenderer: MemorySnapshotRendering, Sendable {
    public init() {}

    public func render(_ snapshot: MemorySnapshot) throws -> String {
        try validate(identifier: snapshot.sessionID, field: "session_id")
        try validate(identifier: snapshot.saveID, field: "save_id")
        try validate(identifier: snapshot.objectiveID, field: "objective_id")

        let frontmatter = [
            "source: \"conduit\"",
            "type: \"session-summary\"",
            "schema: 1",
            "session_id: \(yaml(snapshot.sessionID))",
            "save_id: \(yaml(snapshot.saveID))",
            "objective_id: \(yaml(snapshot.objectiveID))",
            "created_at: \(yaml(iso8601(snapshot.createdAt)))",
            "started_at: \(yaml(iso8601(snapshot.startedAt)))",
            "ended_at: \(snapshot.endedAt.map { yaml(iso8601($0)) } ?? "null")",
            "objective_status: \(yaml(safeText(snapshot.objectiveStatus)))"
        ].joined(separator: "\n")

        let title = markdownHeading(snapshot.objectiveTitle, empty: "Untitled objective")
        let desiredOutcome = markdownBlock(snapshot.desiredOutcome, empty: "Not set.")
        let status = "\(markdownInline(snapshot.objectiveStatus, empty: "Not set.")) · \(planProgress(snapshot.planSteps))"
        let plan = renderPlan(snapshot.planSteps)
        let outcome = markdownBlock(snapshot.sessionOutcome, empty: "Not yet ended.")
        let apps = renderApps(snapshot.appNames)

        return """
        ---
        \(frontmatter)
        ---

        # \(title)

        ## Desired outcome
        \(desiredOutcome)

        ## Status
        \(status)

        ## Plan
        \(plan)

        ## Session outcome
        \(outcome)

        ## Apps used
        \(apps)
        """
    }

    private func validate(identifier: String, field: String) throws {
        guard !identifier.isEmpty,
              identifier.count <= 120,
              identifier.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else {
            throw MemorySnapshotRenderError.invalidIdentifier(field)
        }
    }

    private func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withColonSeparatorInTimeZone]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    private func yaml(_ value: String) -> String {
        let escaped = safeText(value)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }

    private func safeText(_ value: String) -> String {
        ConduitLog.redact(value.replacingOccurrences(of: "\0", with: ""))
    }

    private func markdownHeading(_ value: String, empty: String) -> String {
        let text = oneLine(value, empty: empty)
        return escapeMarkdown(text, escapeLeadingSyntax: true)
    }

    private func markdownInline(_ value: String, empty: String) -> String {
        let text = oneLine(value, empty: empty)
        return escapeMarkdown(text, escapeLeadingSyntax: false)
    }

    private func markdownBlock(_ value: String, empty: String) -> String {
        let text = safeText(value)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "_\(empty)_"
        }
        return text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { escapeMarkdown(String($0), escapeLeadingSyntax: true) }
            .joined(separator: "\n")
    }

    private func oneLine(_ value: String, empty: String) -> String {
        let text = safeText(value)
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? empty : text
    }

    private func escapeMarkdown(_ value: String, escapeLeadingSyntax: Bool) -> String {
        let normalized = value.replacingOccurrences(of: "\\", with: "\\\\")
        guard escapeLeadingSyntax else { return normalized }
        let leading = normalized.prefix { $0 == " " || $0 == "\t" }
        let remainder = normalized.dropFirst(leading.count)
        guard let first = remainder.first,
              "#-*+>\"`".contains(first) || first.isNumber else {
            return normalized
        }
        return String(leading) + "\\" + remainder
    }

    private func planProgress(_ steps: [MemoryPlanStep]) -> String {
        let complete = steps.filter { $0.status == "done" || $0.status == "skipped" }.count
        return "\(complete)/\(steps.count) steps complete"
    }

    private func renderPlan(_ steps: [MemoryPlanStep]) -> String {
        guard !steps.isEmpty else { return "_No plan steps._" }
        return steps.map { step in
            let marker: String
            switch step.status {
            case "done": marker = "x"
            case "skipped", "blocked": marker = "-"
            default: marker = " "
            }
            let label = markdownInline(step.description, empty: "Untitled step")
            let suffix = step.status == "done" || step.status == "pending" || step.status == "in_progress"
                ? ""
                : " (\(markdownInline(step.status, empty: "unknown")))"
            return "- [\(marker)] \(label)\(suffix)"
        }.joined(separator: "\n")
    }

    private func renderApps(_ appNames: [String]) -> String {
        let unique = uniqueAppNames(appNames)
        guard !unique.isEmpty else { return "_No apps recorded._" }
        return unique.map { "- \(escapeMarkdown($0, escapeLeadingSyntax: true))" }.joined(separator: "\n")
    }

    private func uniqueAppNames(_ appNames: [String]) -> [String] {
        var byKey: [String: String] = [:]
        for rawName in appNames {
            let name = oneLine(rawName, empty: "")
            guard !name.isEmpty else { continue }
            let key = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            if byKey[key] == nil { byKey[key] = name }
        }
        let stableLocale = Locale(identifier: "en_US_POSIX")
        return byKey.values.sorted {
            $0.compare(
                $1,
                options: [.caseInsensitive, .diacriticInsensitive, .numeric],
                range: nil,
                locale: stableLocale
            ) == .orderedAscending
        }
    }
}
