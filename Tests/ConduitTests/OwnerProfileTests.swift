import ConduitCore
import Foundation
import Testing

/// Each test gets its own throwaway root; nothing touches real user state.
private func tempRoot() -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("conduit-profile-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct OwnerProfileTests {
    @Test func missingProfileLoadsEmptyWithoutError() {
        let result = ProfileStore(root: tempRoot()).load()
        #expect(result.bundle == ProfileBundle())
        #expect(result.quarantined.isEmpty)
        #expect(!result.bundle.hasBaseCV)
    }

    @Test func saveThenLoadRoundTripsEveryField() throws {
        let root = tempRoot()
        var bundle = ProfileBundle()
        bundle.baseCVText = "Jane Doe\nProduct manager, 8 years"
        bundle.profile.targetRoles = ["Product Manager", "Senior PM"]
        bundle.profile.locations = ["London", "Remote"]
        bundle.profile.salaryFloor = 95_000
        bundle.profile.salaryCurrency = "GBP"
        bundle.profile.constraints = "No relocation"
        bundle.writingSamples = ["Sample one", "Sample two"]
        try ProfileStore(root: root).save(bundle)

        let loaded = ProfileStore(root: root).load()
        #expect(loaded.quarantined.isEmpty)
        #expect(loaded.bundle.baseCVText == bundle.baseCVText)
        #expect(loaded.bundle.writingSamples == bundle.writingSamples)
        #expect(loaded.bundle.profile.targetRoles == ["Product Manager", "Senior PM"])
        #expect(loaded.bundle.profile.salaryFloor == 95_000)
        #expect(loaded.bundle.profile.salaryCurrency == "GBP")
        #expect(loaded.bundle.profile.updatedAt != nil)
    }

    @Test func profileIsPlainFilesTheOwnerCanOpen() throws {
        let root = tempRoot()
        var bundle = ProfileBundle()
        bundle.baseCVText = "My CV"
        bundle.writingSamples = ["hello"]
        try ProfileStore(root: root).save(bundle)
        let dir = root.appendingPathComponent("Profile")
        #expect(try String(contentsOf: dir.appendingPathComponent("base-cv.txt"), encoding: .utf8) == "My CV")
        #expect(try String(contentsOf: dir.appendingPathComponent("writing-samples/sample-01.txt"), encoding: .utf8) == "hello")
        let json = try String(contentsOf: dir.appendingPathComponent("profile.json"), encoding: .utf8)
        #expect(json.contains("targetRoles"))
        let attrs = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("profile.json").path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    @Test func corruptProfileIsSetAsideNotOverwritten() throws {
        let root = tempRoot()
        let store = ProfileStore(root: root)
        var bundle = ProfileBundle()
        bundle.baseCVText = "CV kept"
        try store.save(bundle)
        let json = root.appendingPathComponent("Profile/profile.json")
        try Data("{not json".utf8).write(to: json)

        let loaded = store.load()
        #expect(loaded.quarantined.count == 1)
        #expect(loaded.quarantined.first?.hasPrefix("profile.json.corrupt-") == true)
        #expect(loaded.bundle.profile == OwnerProfile())
        #expect(loaded.bundle.baseCVText == "CV kept", "the healthy CV file still loads")
        #expect(!FileManager.default.fileExists(atPath: json.path))
        let aside = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Profile").path)
            .filter { $0.hasPrefix("profile.json.corrupt-") }
        #expect(aside.count == 1)
        // The set-aside copy keeps the owner's bytes.
        let kept = try String(contentsOf: root.appendingPathComponent("Profile/\(aside[0])"), encoding: .utf8)
        #expect(kept == "{not json")

        // A fresh save works and does not clobber the quarantined copy.
        try store.save(loaded.bundle)
        #expect(store.load().quarantined.isEmpty)
    }

    @Test func nonUTF8CVIsSetAside() throws {
        let root = tempRoot()
        let store = ProfileStore(root: root)
        try store.save(ProfileBundle())
        try Data([0xFF, 0xFE, 0xFD]).write(to: root.appendingPathComponent("Profile/base-cv.txt"))
        let loaded = store.load()
        #expect(loaded.quarantined.count == 1)
        #expect(loaded.bundle.baseCVText.isEmpty)
    }

    @Test func restartPersistsViaFreshStoreInstance() throws {
        let root = tempRoot()
        var bundle = ProfileBundle()
        bundle.baseCVText = "CV"
        ProfileQuestionnaire.apply("PM, Product Owner", to: .targetRoles, in: &bundle)
        ProfileQuestionnaire.apply("Berlin", to: .locations, in: &bundle)
        ProfileQuestionnaire.apply("$90k", to: .salaryFloor, in: &bundle)
        try ProfileStore(root: root).save(bundle)
        // "Restart": nothing is held in memory; a brand new store reads the files.
        let reloaded = ProfileStore(root: root).load().bundle
        #expect(reloaded.profile.targetRoles == ["PM", "Product Owner"])
        #expect(reloaded.profile.salaryFloor == 90_000)
        #expect(ProfileQuestionnaire.missingRequired(in: reloaded).isEmpty)
    }

    @Test func removedWritingSamplesDoNotLinger() throws {
        let root = tempRoot()
        let store = ProfileStore(root: root)
        try store.save(ProfileBundle(writingSamples: ["a", "b", "c"]))
        try store.save(ProfileBundle(writingSamples: ["a"]))
        #expect(store.load().bundle.writingSamples == ["a"])
    }

    @Test func questionnaireParsing() {
        #expect(ProfileQuestionnaire.list(from: "PM, pm\n Designer ;;") == ["PM", "Designer"])
        #expect(ProfileQuestionnaire.salary(from: "120,000") == 120_000)
        #expect(ProfileQuestionnaire.salary(from: "$85k") == 85_000)
        #expect(ProfileQuestionnaire.salary(from: "") == nil)
        #expect(ProfileQuestionnaire.salary(from: "lots") == nil)
        #expect(ProfileQuestionnaire.salary(from: "-5") == nil)
    }

    @Test func emptyCVAnswerNeverErasesExistingCV() {
        var bundle = ProfileBundle(baseCVText: "keep me")
        ProfileQuestionnaire.apply("   ", to: .baseCV, in: &bundle)
        #expect(bundle.baseCVText == "keep me")
    }

    @Test func missingRequiredListsUnansweredQuestions() {
        let missing = ProfileQuestionnaire.missingRequired(in: ProfileBundle())
        #expect(missing.count == 3)
        var bundle = ProfileBundle(profile: OwnerProfile(baseCVReference: "/x/cv.pdf"))
        #expect(!ProfileQuestionnaire.missingRequired(in: bundle).contains("Paste your base CV"))
        bundle.profile.targetRoles = ["PM"]
        bundle.profile.locations = ["Remote"]
        #expect(ProfileQuestionnaire.missingRequired(in: bundle).isEmpty)
    }
}

@Suite struct GoalWorkspaceTests {
    @Test func rejectsBadGoalIDs() {
        let ws = GoalWorkspace(root: tempRoot())
        for bad in ["", "..", "a/b", "../x", String(repeating: "a", count: 65), "a b", "é"] {
            #expect(throws: GoalWorkspaceError.invalidGoalID) { _ = try ws.directory(forGoalID: bad) }
        }
        #expect((try? ws.directory(forGoalID: "goal_abc-123")) != nil)
    }

    @Test func ensureCreatesFilesFolderAndListsWhatWasMade() throws {
        let ws = GoalWorkspace(root: tempRoot())
        let files = try ws.ensure(goalID: "goal_1")
        try Data("x".utf8).write(to: files.appendingPathComponent("listings.csv"))
        try FileManager.default.createDirectory(at: files.appendingPathComponent("cv"), withIntermediateDirectories: true)
        try Data("y".utf8).write(to: files.appendingPathComponent("cv/a.txt"))
        #expect(try ws.listFiles(goalID: "goal_1") == ["cv/a.txt", "listings.csv"])
    }

    @Test func resolveRefusesEscapes() throws {
        let root = tempRoot()
        let ws = GoalWorkspace(root: root)
        let files = try ws.ensure(goalID: "g")
        for bad in ["../goal.json", "/etc/passwd", "~/x", "a/../../b", ""] {
            #expect(throws: GoalWorkspaceError.pathEscapesWorkspace) { _ = try ws.resolve(goalID: "g", relativePath: bad) }
        }
        let outside = root.appendingPathComponent("secret.txt")
        try Data("s".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: files.appendingPathComponent("link"), withDestinationURL: outside)
        #expect(throws: GoalWorkspaceError.pathEscapesWorkspace) { _ = try ws.resolve(goalID: "g", relativePath: "link") }
        #expect((try? ws.resolve(goalID: "g", relativePath: "ok/new.txt")) != nil)
    }
}
