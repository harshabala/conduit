import Foundation

public enum BrowserKind: String, Codable, CaseIterable, Sendable {
    case brave, safari

    public var displayName: String { self == .brave ? "Brave" : "Safari" }
    public var bundleID: String { self == .brave ? "com.brave.Browser" : "com.apple.Safari" }
    /// Whether the browser's scripting dictionary exposes a private/incognito flag per window
    /// (Brave: `mode` is `normal` or `incognito`; Safari: no such property).
    public var exposesPrivateMode: Bool { self == .brave }
    /// Whether the page text can be read without turning on a second browser setting
    /// (Safari: `text of tab`; Brave: only via JavaScript, which needs "Allow JavaScript from Apple Events").
    public var supportsPageTextWithoutJavaScript: Bool { self == .safari }
}

public struct BrowserTab: Equatable, Sendable {
    public var title: String
    public var url: String
    public init(title: String, url: String) {
        self.title = title
        self.url = url
    }
}

public struct BrowserWindow: Equatable, Sendable {
    /// nil when the browser does not tell us.
    public var isPrivate: Bool?
    public var tabs: [BrowserTab]
    /// Index into `tabs` of the selected tab, if known.
    public var activeIndex: Int?
    public init(isPrivate: Bool?, tabs: [BrowserTab], activeIndex: Int?) {
        self.isPrivate = isPrivate
        self.tabs = tabs
        self.activeIndex = activeIndex
    }
}

/// The only place that talks to a real browser. Production uses scripting; tests use a fake.
public protocol BrowserTabSource: Sendable {
    /// Windows front to back. Must not launch the browser if it is not running.
    func windows(of browser: BrowserKind) async throws -> [BrowserWindow]
    /// Visible text of the selected tab of the front window. Only called after every check passed.
    func frontTabText(of browser: BrowserKind) async throws -> String?
}

/// Owner-controlled settings. Off by default: no consent, no reading, no page text.
public struct TabReadSettings: Codable, Equatable, Sendable {
    public var consentedBrowsers: Set<BrowserKind> = []
    /// Separate opt-in for page text; titles and URLs do not imply it.
    public var readPageText: Bool = false
    /// Hosts to never read: `bank.com` also covers `www.bank.com`.
    public var excludedSites: [String] = []
    public init() {}
}

public enum SiteExclusion {
    /// "https://www.Bank.com/x", "*.bank.com", " bank.com " -> "bank.com" / "www.bank.com"; nil if unusable.
    public static func normalize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("*.") { s.removeFirst(2) }
        if s.contains("://") { s = URL(string: s)?.host ?? "" }
        else if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        guard !s.isEmpty, s.count <= 253,
              s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }),
              !s.hasPrefix("."), !s.hasSuffix(".") else { return nil }
        return s
    }

    public static func isExcluded(urlString: String, exclusions: [String]) -> Bool {
        guard let host = URL(string: urlString)?.host?.lowercased() else { return true } // unparseable: skip
        for entry in exclusions {
            guard let e = normalize(entry) else { continue }
            if host == e || host.hasSuffix("." + e) { return true }
        }
        return false
    }
}

public struct TabSnapshotTab: Equatable, Sendable {
    public var title: String
    public var url: String
    public var isFront: Bool
}

public struct TabSnapshot: Equatable, Sendable {
    public var browser: BrowserKind
    public var tabs: [TabSnapshotTab]
    public var frontPageText: String?
    public var skippedExcluded: Int
    public var skippedPrivate: Int
    public var skippedNonWeb: Int
    /// True when the browser cannot say which windows are private, so none could be filtered out.
    public var privateModeUnknown: Bool

    /// One-line audit summary. Never contains titles, URLs or page text.
    public var auditSummary: String {
        var s = "Read \(tabs.count) tab(s) from \(browser.displayName)"
        s += frontPageText == nil ? " (no page text)" : " (front tab text included)"
        s += "; skipped \(skippedExcluded) excluded, \(skippedPrivate) private, \(skippedNonWeb) non-web"
        if privateModeUnknown { s += "; \(browser.displayName) does not report private windows" }
        return s
    }
}

public enum TabReadError: Error, Equatable {
    case notConsented(BrowserKind)
}

/// Applies consent, exclusions and private-window rules around a `BrowserTabSource`.
public struct TabReader: Sendable {
    public static let maxTabs = 100
    public static let maxTextCharacters = 20_000

    let source: BrowserTabSource
    public init(source: BrowserTabSource) { self.source = source }

    public func read(_ browser: BrowserKind, settings: TabReadSettings) async throws -> TabSnapshot {
        guard settings.consentedBrowsers.contains(browser) else { throw TabReadError.notConsented(browser) }
        let windows = try await source.windows(of: browser)
        var snap = TabSnapshot(
            browser: browser, tabs: [], frontPageText: nil, skippedExcluded: 0, skippedPrivate: 0,
            skippedNonWeb: 0, privateModeUnknown: !browser.exposesPrivateMode
        )
        var frontKept = false
        for (wIndex, window) in windows.enumerated() {
            if window.isPrivate == true {
                snap.skippedPrivate += window.tabs.count
                continue
            }
            for (tIndex, tab) in window.tabs.enumerated() {
                guard let clean = Self.webURL(tab.url) else { snap.skippedNonWeb += 1; continue }
                if SiteExclusion.isExcluded(urlString: clean, exclusions: settings.excludedSites) {
                    snap.skippedExcluded += 1
                    continue
                }
                guard snap.tabs.count < Self.maxTabs else { continue }
                let isFront = wIndex == 0 && window.activeIndex == tIndex
                if isFront { frontKept = true }
                snap.tabs.append(TabSnapshotTab(title: String(tab.title.prefix(300)), url: clean, isFront: isFront))
            }
        }
        // Page text: opt-in, front tab of the front window only, and only once that tab passed every filter.
        if settings.readPageText, frontKept, windows.first?.isPrivate != true,
           browser.supportsPageTextWithoutJavaScript,
           let text = try await source.frontTabText(of: browser) {
            snap.frontPageText = String(text.prefix(Self.maxTextCharacters))
        }
        return snap
    }

    /// http(s) only; userinfo and fragment removed. nil for anything else (about:, file:, chrome:...).
    static func webURL(_ raw: String) -> String? {
        guard var c = URLComponents(string: raw), let scheme = c.scheme?.lowercased(),
              scheme == "http" || scheme == "https", c.host?.isEmpty == false else { return nil }
        c.user = nil
        c.password = nil
        c.fragment = nil
        return c.string
    }
}

/// Parses the tab-separated lines our scripts print: `mode \t isActive \t title \t url`.
public enum BrowserScriptParser {
    public static func parse(_ output: String) -> [BrowserWindow] {
        var windows: [BrowserWindow] = []
        var currentKey: String?
        for line in output.split(whereSeparator: \.isNewline) {
            let f = line.split(separator: "\t", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
            guard f.count == 5 else { continue } // window id, mode, active, title, url
            if f[0] != currentKey {
                currentKey = f[0]
                let priv: Bool? = f[1] == "incognito" ? true : (f[1] == "normal" ? false : nil)
                windows.append(BrowserWindow(isPrivate: priv, tabs: [], activeIndex: nil))
            }
            if f[2] == "true" { windows[windows.count - 1].activeIndex = windows[windows.count - 1].tabs.count }
            windows[windows.count - 1].tabs.append(BrowserTab(title: f[3], url: f[4]))
        }
        return windows
    }
}

/// Reads and writes `Browser/tab-settings.json`. A corrupt file loads as the safe default (nothing consented).
public final class TabReadSettingsStore {
    let url: URL
    public init(root: URL) { url = root.appendingPathComponent("Browser/tab-settings.json") }

    public func load() -> TabReadSettings {
        guard let data = try? Data(contentsOf: url) else { return TabReadSettings() }
        if let s = try? JSONDecoder().decode(TabReadSettings.self, from: data) { return s }
        let aside = url.deletingLastPathComponent()
            .appendingPathComponent("tab-settings.json.corrupt-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.moveItem(at: url, to: aside)
        return TabReadSettings()
    }

    public func save(_ settings: TabReadSettings) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        var s = settings
        s.excludedSites = settings.excludedSites.compactMap(SiteExclusion.normalize)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(s).write(to: url, options: .atomic)
    }
}
