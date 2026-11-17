import AppKit
import ConduitCore
import Foundation

/// Real browser access through the browsers' own AppleScript dictionaries (read-only commands).
/// NOT exercised by tests or by the agent that wrote it: first use triggers macOS's Automation prompt
/// for the browser. It runs only from the explicit "Read tabs" button, after consent, on a background queue.
struct AppleScriptTabSource: BrowserTabSource {
    private func running(_ b: BrowserKind) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: b.bundleID).isEmpty
    }

    private func script(for b: BrowserKind) -> String {
        switch b {
        case .brave:
            return """
            tell application id "com.brave.Browser"
              set out to ""
              set wi to 0
              repeat with w in windows
                set wi to wi + 1
                set m to (mode of w) as text
                set ai to active tab index of w
                set i to 0
                repeat with t in tabs of w
                  set i to i + 1
                  set out to out & wi & tab & m & tab & ((i = ai) as text) & tab & (title of t) & tab & (URL of t) & linefeed
                end repeat
              end repeat
              return out
            end tell
            """
        case .safari:
            return """
            tell application id "com.apple.Safari"
              set out to ""
              set wi to 0
              repeat with w in windows
                set wi to wi + 1
                set cur to current tab of w
                repeat with t in tabs of w
                  set out to out & wi & tab & "unknown" & tab & ((t is cur) as text) & tab & (name of t) & tab & (URL of t) & linefeed
                end repeat
              end repeat
              return out
            end tell
            """
        }
    }

    private func run(_ source: String) async throws -> String? {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                var err: NSDictionary?
                let result = NSAppleScript(source: source)?.executeAndReturnError(&err)
                if let err { cont.resume(throwing: NSError(domain: "AppleScript", code: 1, userInfo: err as? [String: Any])) }
                else { cont.resume(returning: result?.stringValue) }
            }
        }
    }

    func windows(of browser: BrowserKind) async throws -> [BrowserWindow] {
        guard running(browser) else { return [] } // never launch the browser
        return BrowserScriptParser.parse(try await run(script(for: browser)) ?? "")
    }

    func frontTabText(of browser: BrowserKind) async throws -> String? {
        guard running(browser), browser == .safari else { return nil }
        return try await run("tell application id \"com.apple.Safari\" to return text of current tab of front window")
    }
}

extension AppModel {
    func grantTabConsent(_ browser: BrowserKind) {
        tabSettings.consentedBrowsers.insert(browser)
        saveTabSettings()
    }

    func revokeTabConsent(_ browser: BrowserKind) {
        tabSettings.consentedBrowsers.remove(browser)
        saveTabSettings()
    }

    func saveTabSettings() {
        do {
            try TabReadSettingsStore(root: AppSupportJSON.rootURL).save(tabSettings)
            tabSettings = TabReadSettingsStore(root: AppSupportJSON.rootURL).load()
        } catch { tabNotice = "Tab settings not saved: \(error.localizedDescription)" }
    }

    func requestTabConsent(_ browser: BrowserKind) {
        actions.proposeBrowserConsent(on: self, browser: browser)
    }

    /// Reads tabs through `source` (a fake in tests). Consent and filters live in `TabReader`.
    func readTabs(_ browser: BrowserKind, source: BrowserTabSource = AppleScriptTabSource()) async {
        do {
            let snap = try await TabReader(source: source).read(browser, settings: tabSettings)
            lastTabSnapshot = snap
            tabNotice = snap.auditSummary
            actions.recordTabRead(on: self, summary: snap.auditSummary)
        } catch TabReadError.notConsented(let b) {
            tabNotice = "Allow \(b.displayName) first."
        } catch {
            tabNotice = "Could not read \(browser.displayName) tabs: \(error.localizedDescription)"
        }
    }
}
