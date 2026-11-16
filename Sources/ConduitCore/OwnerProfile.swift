import Foundation

/// Structured part of the owner's profile (`Profile/profile.json`). The base CV text and
/// writing samples live beside it as plain text files so the owner can open and edit them.
public struct OwnerProfile: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var targetRoles: [String]
    public var locations: [String]
    /// Minimum acceptable yearly pay in `salaryCurrency` units; nil when the owner has no floor.
    public var salaryFloor: Int?
    public var salaryCurrency: String
    /// Free text: visa, remote only, industries to avoid, notice period, and so on.
    public var constraints: String
    /// Optional path of the CV file the owner keeps elsewhere (a reference, never read silently).
    public var baseCVReference: String?
    public var updatedAt: Date?

    public init(
        schemaVersion: Int = 1,
        targetRoles: [String] = [],
        locations: [String] = [],
        salaryFloor: Int? = nil,
        salaryCurrency: String = "USD",
        constraints: String = "",
        baseCVReference: String? = nil,
        updatedAt: Date? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.targetRoles = targetRoles
        self.locations = locations
        self.salaryFloor = salaryFloor
        self.salaryCurrency = salaryCurrency
        self.constraints = constraints
        self.baseCVReference = baseCVReference
        self.updatedAt = updatedAt
    }
}

/// Everything the profile holds: structured fields, base CV text and writing samples.
public struct ProfileBundle: Equatable, Sendable {
    public var profile: OwnerProfile
    public var baseCVText: String
    public var writingSamples: [String]

    public init(profile: OwnerProfile = OwnerProfile(), baseCVText: String = "", writingSamples: [String] = []) {
        self.profile = profile
        self.baseCVText = baseCVText
        self.writingSamples = writingSamples
    }

    public var hasBaseCV: Bool {
        !baseCVText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !(profile.baseCVReference ?? "").isEmpty
    }
}

/// One question of the short profile questionnaire.
public struct ProfileQuestion: Identifiable, Equatable, Sendable {
    public enum Field: String, Sendable {
        case targetRoles, locations, salaryFloor, constraints, baseCV, writingSample
    }

    public let field: Field
    public let prompt: String
    public let hint: String
    public let required: Bool
    public let multiline: Bool
    public var id: String { field.rawValue }
}

public enum ProfileQuestionnaire {
    public static let questions: [ProfileQuestion] = [
        ProfileQuestion(
            field: .baseCV, prompt: "Paste your base CV",
            hint: "Plain text. Conduit never invents experience beyond it.", required: true, multiline: true
        ),
        ProfileQuestion(
            field: .targetRoles, prompt: "Which roles do you want?",
            hint: "One per line or comma separated.", required: true, multiline: false
        ),
        ProfileQuestion(
            field: .locations, prompt: "Where can you work?",
            hint: "Cities, countries, or Remote.", required: true, multiline: false
        ),
        ProfileQuestion(
            field: .salaryFloor, prompt: "Salary floor per year",
            hint: "A number, or leave empty.", required: false, multiline: false
        ),
        ProfileQuestion(
            field: .constraints, prompt: "Constraints",
            hint: "Visa, notice period, industries to avoid.", required: false, multiline: true
        ),
        ProfileQuestion(
            field: .writingSample, prompt: "A writing sample in your voice",
            hint: "An email or paragraph you wrote. Optional.", required: false, multiline: true
        )
    ]

    /// Split "a, b\nc" into trimmed, non-empty, de-duplicated items (order kept).
    public static func list(from text: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for part in text.split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ";" }) {
            let item = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !item.isEmpty, seen.insert(item.lowercased()).inserted { out.append(item) }
        }
        return out
    }

    /// Parse "120,000", "$90k", "90k" into a whole number; nil for empty or unreadable input.
    public static func salary(from text: String) -> Int? {
        var s = text.lowercased().filter { !$0.isWhitespace && $0 != "," && $0 != "$" }
        guard !s.isEmpty else { return nil }
        var multiplier = 1.0
        if s.hasSuffix("k") {
            multiplier = 1000
            s.removeLast()
        }
        guard let value = Double(s), value >= 0, value.isFinite else { return nil }
        let result = value * multiplier
        guard result <= 100_000_000 else { return nil }
        return Int(result.rounded())
    }

    /// Apply one answer to a bundle. Empty answers clear optional fields but never erase the CV.
    public static func apply(_ answer: String, to field: ProfileQuestion.Field, in bundle: inout ProfileBundle) {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch field {
        case .baseCV: if !trimmed.isEmpty { bundle.baseCVText = trimmed }
        case .targetRoles: bundle.profile.targetRoles = list(from: trimmed)
        case .locations: bundle.profile.locations = list(from: trimmed)
        case .salaryFloor: bundle.profile.salaryFloor = salary(from: trimmed)
        case .constraints: bundle.profile.constraints = trimmed
        case .writingSample:
            if !trimmed.isEmpty, !bundle.writingSamples.contains(trimmed) { bundle.writingSamples.append(trimmed) }
        }
    }

    /// Prompts of required questions that are still unanswered.
    public static func missingRequired(in bundle: ProfileBundle) -> [String] {
        questions.filter { q in
            guard q.required else { return false }
            switch q.field {
            case .baseCV: return !bundle.hasBaseCV
            case .targetRoles: return bundle.profile.targetRoles.isEmpty
            case .locations: return bundle.profile.locations.isEmpty
            default: return false
            }
        }.map(\.prompt)
    }
}

/// Plain-file store under `<root>/Profile/`:
/// `profile.json`, `base-cv.txt`, `writing-samples/sample-NN.txt`.
/// Writes are atomic and private to the owner (0600 files, 0700 folders). An unreadable
/// `profile.json` is set aside as `profile.json.corrupt-<time>` and never overwritten.
public final class ProfileStore {
    public struct LoadResult: Equatable, Sendable {
        public var bundle: ProfileBundle
        /// Names of files that could not be read and were set aside.
        public var quarantined: [String]
    }

    public static let profileFile = "profile.json"
    public static let cvFile = "base-cv.txt"
    public static let samplesDir = "writing-samples"

    public let directory: URL
    private let fm = FileManager.default

    public init(root: URL) {
        directory = root.appendingPathComponent("Profile", isDirectory: true)
    }

    private var profileURL: URL { directory.appendingPathComponent(Self.profileFile) }
    private var cvURL: URL { directory.appendingPathComponent(Self.cvFile) }
    private var samplesURL: URL { directory.appendingPathComponent(Self.samplesDir, isDirectory: true) }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public func load() -> LoadResult {
        var bundle = ProfileBundle()
        var quarantined: [String] = []

        if let data = try? Data(contentsOf: profileURL) {
            if let decoded = try? Self.decoder.decode(OwnerProfile.self, from: data) {
                bundle.profile = decoded
            } else if let aside = setAside(profileURL) {
                quarantined.append(aside)
            }
        }
        if let data = try? Data(contentsOf: cvURL) {
            if let text = String(data: data, encoding: .utf8) {
                bundle.baseCVText = text
            } else if let aside = setAside(cvURL) {
                quarantined.append(aside)
            }
        }
        if let names = try? fm.contentsOfDirectory(atPath: samplesURL.path) {
            for name in names.filter({ $0.hasPrefix("sample-") && $0.hasSuffix(".txt") }).sorted() {
                let url = samplesURL.appendingPathComponent(name)
                if let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) {
                    bundle.writingSamples.append(text)
                } else if let aside = setAside(url) {
                    quarantined.append(aside)
                }
            }
        }
        return LoadResult(bundle: bundle, quarantined: quarantined)
    }

    /// Writes the whole bundle. Throws on any failure so the caller can tell the owner.
    public func save(_ bundle: ProfileBundle, now: Date = Date()) throws {
        try makePrivateDirectory(directory)
        try makePrivateDirectory(samplesURL)

        var profile = bundle.profile
        profile.updatedAt = now
        try writePrivate(try Self.encoder.encode(profile), to: profileURL)
        try writePrivate(Data(bundle.baseCVText.utf8), to: cvURL)

        var wanted = Set<String>()
        for (index, text) in bundle.writingSamples.enumerated() {
            let name = String(format: "sample-%02d.txt", index + 1)
            wanted.insert(name)
            try writePrivate(Data(text.utf8), to: samplesURL.appendingPathComponent(name))
        }
        for stale in (try? fm.contentsOfDirectory(atPath: samplesURL.path)) ?? []
        where stale.hasPrefix("sample-") && stale.hasSuffix(".txt") && !wanted.contains(stale) {
            try? fm.removeItem(at: samplesURL.appendingPathComponent(stale))
        }
    }

    private func makePrivateDirectory(_ url: URL) throws {
        try fm.createDirectory(
            at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
    }

    private func writePrivate(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func setAside(_ url: URL) -> String? {
        let stamp = Int(Date().timeIntervalSince1970)
        var aside = url.deletingLastPathComponent().appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)")
        var n = 1
        while fm.fileExists(atPath: aside.path) {
            aside = url.deletingLastPathComponent().appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)-\(n)")
            n += 1
        }
        do {
            try fm.moveItem(at: url, to: aside)
            return aside.lastPathComponent
        } catch {
            return nil
        }
    }
}
