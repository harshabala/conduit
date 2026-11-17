import Foundation

/// One thing in the goal inbox: a step waiting on the owner (approval or a typed answer).
public struct InboxItemDTO: Decodable, Identifiable, Equatable, Sendable {
    public let id: String
    public let goalID: String
    public let goalTitle: String
    public let stepID: String
    public let stepTitle: String
    /// `"approval"` or `"answer"`.
    public let needs: String
    /// Declared risk tier, `"R0"`...`"R4"`.
    public let risk: String
    public let reads: [String]
    public let writes: [String]
    public let fingerprint: String
    public let question: String?
    public let note: String?

    enum CodingKeys: String, CodingKey {
        case id, needs, risk, reads, writes, fingerprint, question, note
        case goalID = "goal_id", goalTitle = "goal_title", stepID = "step_id", stepTitle = "step_title"
    }

    public var isApproval: Bool { needs == "approval" }
}

public struct GoalInboxResponse: Decodable, Sendable {
    public let items: [InboxItemDTO]
}

/// Ties an app-side approval action to the exact sidecar step it covers.
public enum GoalApprovalKey {
    /// Stored as the action's target fingerprint: `goal|<goal id>|<step id>|<step fingerprint>`.
    public static func make(goalID: String, stepID: String, fingerprint: String) -> String {
        "goal|\(goalID)|\(stepID)|\(fingerprint)"
    }

    public static func parse(_ key: String) -> (goalID: String, stepID: String, fingerprint: String)? {
        let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, parts[0] == "goal", !parts[1].isEmpty, !parts[2].isEmpty, !parts[3].isEmpty
        else { return nil }
        return (parts[1], parts[2], parts[3])
    }
}

public enum GoalTemplates {
    /// Body for `POST /v1/goals` that plans "Find PM roles". The sidecar plans the steps (questions for
    /// anything the profile lacks, research, spreadsheet, CV variants, review); results come from whichever
    /// provider adapter the sidecar has, which today is the fake demo adapter only.
    public static func findRolesBody(profile bundle: ProfileBundle) -> [String: Any] {
        var profile: [String: Any] = [
            "target_roles": bundle.profile.targetRoles,
            "locations": bundle.profile.locations,
            "constraints": bundle.profile.constraints,
            "base_cv": bundle.baseCVText
        ]
        if let floor = bundle.profile.salaryFloor { profile["salary_floor"] = floor }
        return ["template": "find_roles", "profile": profile]
    }
}
