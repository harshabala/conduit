@testable import Conduit
import Foundation
import Testing

extension StatefulTests {
    @Suite struct PersistenceTests {
        init() {
            TestSupport.isolate()
        }

        @Test func storageIsIsolatedFromRealUserState() {
            #expect(AppSupportJSON.rootURL == TestSupport.root)
            #expect(!AppSupportJSON.rootURL.path.contains("Application Support"))
        }

        @Test func roundTripsWithISODates() throws {
            let obj = Objective.create(title: "Round trip")
            AppSupportJSON.save([obj], filename: "rt.json")
            let loaded: [Objective] = try #require(AppSupportJSON.load(filename: "rt.json"))
            #expect(loaded.first?.id == obj.id)
            #expect(loaded.first?.plan.steps.count == obj.plan.steps.count)
        }

        @Test func corruptFileIsQuarantinedNotOverwritten() throws {
            let name = "corrupt-\(UUID().uuidString).json"
            let url = AppSupportJSON.rootURL.appendingPathComponent(name)
            try Data("{not json".utf8).write(to: url)
            let loaded: [Objective]? = AppSupportJSON.load(filename: name)
            #expect(loaded == nil)
            #expect(!FileManager.default.fileExists(atPath: url.path))
            let aside = try FileManager.default.contentsOfDirectory(atPath: AppSupportJSON.rootURL.path)
                .filter { $0.hasPrefix("\(name).corrupt-") }
            #expect(aside.count == 1)
        }

        @Test func missingFileLoadsNil() {
            let loaded: [Objective]? = AppSupportJSON.load(filename: "never-written.json")
            #expect(loaded == nil)
        }

        @Test func actionAuditKeepsNewest200AndMigratesLegacyConsentRows() {
            var actions = (0..<205).map { i in
                ConduitAction.propose(
                    kind: .copyToClipboard, title: "a\(i)", detail: "", payload: .text("x"),
                    objectiveID: nil, planStepID: nil, sessionID: "s", fingerprint: "fp"
                )
            }
            actions[0].kind = .openApp
            actions[0].targetFingerprint = "computer_use|s|chat|abc"
            ActionStore.shared.save(actions)

            let loaded = ActionPipeline().load()
            #expect(loaded.count == 200)
            #expect(loaded.first?.title == "a0")
            #expect(loaded.first?.kind == .computerUseConsent)
            #expect(ActionStore.shared.load().first?.kind == .computerUseConsent)
        }
    }
}
