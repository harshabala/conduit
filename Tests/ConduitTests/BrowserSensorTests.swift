import ConduitCore
import Foundation
import Testing

/// Fake browser: records every call so tests can prove what was (not) asked of the browser.
final class FakeBrowser: BrowserTabSource, @unchecked Sendable {
    var windows: [BrowserWindow]
    var text: String? = "front page text"
    private(set) var textCalls = 0
    private(set) var windowCalls = 0
    init(_ windows: [BrowserWindow]) { self.windows = windows }
    func windows(of browser: BrowserKind) async throws -> [BrowserWindow] { windowCalls += 1; return windows }
    func frontTabText(of browser: BrowserKind) async throws -> String? { textCalls += 1; return text }
}

private func consented(_ b: BrowserKind = .safari, text: Bool = false, excluded: [String] = []) -> TabReadSettings {
    var s = TabReadSettings()
    s.consentedBrowsers = [b]
    s.readPageText = text
    s.excludedSites = excluded
    return s
}

private func win(_ urls: [String], active: Int? = 0, priv: Bool? = false) -> BrowserWindow {
    BrowserWindow(isPrivate: priv, tabs: urls.map { BrowserTab(title: "T \($0)", url: $0) }, activeIndex: active)
}

@Suite struct BrowserSensorTests {
    @Test func defaultsAreOff() async {
        let s = TabReadSettings()
        #expect(s.consentedBrowsers.isEmpty && !s.readPageText && s.excludedSites.isEmpty)
        let fake = FakeBrowser([win(["https://a.com"])])
        await #expect(throws: TabReadError.notConsented(.safari)) {
            _ = try await TabReader(source: fake).read(.safari, settings: s)
        }
        #expect(fake.windowCalls == 0, "no consent means the browser is never asked")
    }

    @Test func consentIsPerBrowser() async {
        let fake = FakeBrowser([win(["https://a.com"])])
        await #expect(throws: TabReadError.notConsented(.brave)) {
            _ = try await TabReader(source: fake).read(.brave, settings: consented(.safari))
        }
        #expect(fake.windowCalls == 0)
    }

    @Test func excludedSitesAreDroppedIncludingSubdomains() async throws {
        let fake = FakeBrowser([win(["https://bank.com/a", "https://www.bank.com/b", "https://notbank.com", "https://ok.org/x"], active: 3)])
        let snap = try await TabReader(source: fake).read(.safari, settings: consented(excluded: ["Bank.com", "https://zzz.net/p"]))
        #expect(snap.tabs.map(\.url) == ["https://notbank.com", "https://ok.org/x"])
        #expect(snap.skippedExcluded == 2)
    }

    @Test func privateWindowsAreNeverRead() async throws {
        let fake = FakeBrowser([win(["https://a.com"], priv: false), win(["https://secret.com"], priv: true)])
        let snap = try await TabReader(source: fake).read(.brave, settings: consented(.brave))
        #expect(snap.tabs.map(\.url) == ["https://a.com"])
        #expect(snap.skippedPrivate == 1 && !snap.privateModeUnknown)
    }

    @Test func frontPrivateWindowBlocksPageText() async throws {
        let fake = FakeBrowser([win(["https://secret.com"], priv: true)])
        let snap = try await TabReader(source: fake).read(.safari, settings: consented(.safari, text: true))
        #expect(snap.tabs.isEmpty && snap.frontPageText == nil)
        #expect(fake.textCalls == 0)
    }

    @Test func safariCannotReportPrivateWindowsAndSaysSo() async throws {
        let fake = FakeBrowser([win(["https://a.com"], priv: nil)])
        let snap = try await TabReader(source: fake).read(.safari, settings: consented(.safari))
        #expect(snap.privateModeUnknown)
        #expect(snap.auditSummary.contains("does not report private windows"))
    }

    @Test func pageTextNeedsItsOwnOptInAndOnlyForTheFrontTab() async throws {
        let fake = FakeBrowser([win(["https://a.com", "https://b.com"], active: 1)])
        let off = try await TabReader(source: fake).read(.safari, settings: consented(.safari, text: false))
        #expect(off.frontPageText == nil && fake.textCalls == 0)
        let on = try await TabReader(source: fake).read(.safari, settings: consented(.safari, text: true))
        #expect(on.frontPageText == "front page text" && fake.textCalls == 1)
        #expect(on.tabs.filter(\.isFront).map(\.url) == ["https://b.com"])
    }

    @Test func excludedFrontTabNeverTriggersATextRead() async throws {
        let fake = FakeBrowser([win(["https://bank.com/acct"], active: 0)])
        let snap = try await TabReader(source: fake).read(.safari, settings: consented(.safari, text: true, excluded: ["bank.com"]))
        #expect(snap.frontPageText == nil && fake.textCalls == 0)
    }

    @Test func braveNeverReadsPageTextWithoutJavaScriptSetting() async throws {
        let fake = FakeBrowser([win(["https://a.com"])])
        let snap = try await TabReader(source: fake).read(.brave, settings: consented(.brave, text: true))
        #expect(snap.frontPageText == nil && fake.textCalls == 0)
    }

    @Test func nonWebAndCredentialedURLsAreCleaned() async throws {
        let fake = FakeBrowser([win(["file:///etc/passwd", "about:blank", "javascript:alert(1)", "https://u:p@a.com/x#frag"])])
        let snap = try await TabReader(source: fake).read(.safari, settings: consented())
        #expect(snap.tabs.map(\.url) == ["https://a.com/x"])
        #expect(snap.skippedNonWeb == 3)
    }

    @Test func textIsTruncatedAndAuditSummaryHasNoContent() async throws {
        let fake = FakeBrowser([win(["https://secret-title.com/page"])])
        fake.text = String(repeating: "x", count: 50_000)
        let snap = try await TabReader(source: fake).read(.safari, settings: consented(text: true))
        #expect(snap.frontPageText?.count == TabReader.maxTextCharacters)
        #expect(!snap.auditSummary.contains("secret-title") && !snap.auditSummary.contains("xxx"))
    }

    @Test func scriptOutputParses() {
        let out = "1\tnormal\ttrue\tA\thttps://a.com\n1\tnormal\tfalse\tB\thttps://b.com\n2\tincognito\ttrue\tP\thttps://p.com\nbad line\n"
        let w = BrowserScriptParser.parse(out)
        #expect(w.count == 2 && w[0].tabs.count == 2 && w[0].activeIndex == 0 && w[0].isPrivate == false)
        #expect(w[1].isPrivate == true)
    }

    @Test func settingsPersistNormalisedAndCorruptFileFallsBackToOff() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tabs-\(UUID().uuidString)")
        let store = TabReadSettingsStore(root: root)
        var s = TabReadSettings()
        s.consentedBrowsers = [.brave]
        s.excludedSites = ["https://Mail.Example.com/inbox", "*.bank.com", "bad host!"]
        try store.save(s)
        let back = TabReadSettingsStore(root: root).load()
        #expect(back.consentedBrowsers == [.brave])
        #expect(back.excludedSites == ["mail.example.com", "bank.com"])
        try Data("{nope".utf8).write(to: root.appendingPathComponent("Browser/tab-settings.json"))
        #expect(TabReadSettingsStore(root: root).load() == TabReadSettings())
    }
}
