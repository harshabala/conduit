@testable import Conduit
import ConduitCore
import Foundation
import Testing

extension StatefulTests {
    @Suite struct BrowserConsentTests {
        init() { TestSupport.isolate() }

        @Test func tierAndNoImplicitConsent() {
            #expect(ActionKind.browserConsent.defaultRisk == .r3External)
            #expect(ActionKind.readBrowserTabs.defaultRisk == .r1Prepare)
            #expect(AppModel().tabSettings == TabReadSettings())
        }

        @Test func consentOnlyComesFromApprovingTheAction() async throws {
            let model = AppModel()
            let a = try #require(model.actions.proposeBrowserConsent(on: model, browser: .brave))
            #expect(a.status == .awaitingApproval && a.risk == .r3External)
            #expect(model.tabSettings.consentedBrowsers.isEmpty)
            #expect(model.actions.proposeBrowserConsent(on: model, browser: .brave) == nil, "no duplicate cards")
            model.actions.approveAction(on: model, id: a.id)
            #expect(model.tabSettings.consentedBrowsers == [.brave])
            #expect(TabReadSettingsStore(root: AppSupportJSON.rootURL).load().consentedBrowsers == [.brave])
            #expect(model.actionLog.first { $0.id == a.id }?.status == .succeeded)
            model.revokeTabConsent(.brave)
        }

        @Test func rejectingLeavesConsentOff() throws {
            let model = AppModel()
            let a = try #require(model.actions.proposeBrowserConsent(on: model, browser: .safari))
            model.actions.rejectAction(on: model, id: a.id)
            #expect(model.tabSettings.consentedBrowsers.isEmpty)
            #expect(model.actionLog.first?.status == .cancelled)
        }

        @Test func readIsRefusedWithoutConsentAndAuditedWithoutContentAfter() async throws {
            let model = AppModel()
            let fake = FakeBrowser([BrowserWindow(isPrivate: false, tabs: [BrowserTab(title: "Secret title", url: "https://x.com/p")], activeIndex: 0)])
            await model.readTabs(.safari, source: fake)
            #expect(fake.windowCalls == 0 && model.lastTabSnapshot == nil)
            model.grantTabConsent(.safari)
            await model.readTabs(.safari, source: fake)
            #expect(model.lastTabSnapshot?.tabs.count == 1)
            let row = try #require(model.actionLog.first { $0.kind == .readBrowserTabs })
            #expect(row.status == .succeeded && !row.detail.contains("Secret") && !row.detail.contains("x.com"))
            model.revokeTabConsent(.safari)
        }

        @Test func executorRefusesBrowserKinds() async {
            for kind in [ActionKind.browserConsent, .readBrowserTabs] {
                let a = ConduitAction.propose(kind: kind, title: "t", detail: "", payload: .text(""), objectiveID: nil,
                                              planStepID: nil, sessionID: "s", fingerprint: "f")
                await #expect(throws: (any Error).self) { _ = try await ActionExecutor.run(a) }
            }
        }
    }
}
