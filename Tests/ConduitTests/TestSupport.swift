@testable import Conduit
import Foundation
import Testing

/// Redirects every Conduit state file into one throwaway directory for the test process.
enum TestSupport {
    static let root: URL = {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("conduit-tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        AppSupportJSON.rootOverride = dir
        return dir
    }()

    static func isolate() {
        _ = root
    }

    static func focus(bundleID: String = "com.apple.Notes", window: String = "Draft") -> FocusedAppContext {
        FocusedAppContext(
            bundleID: bundleID,
            appName: "Notes",
            windowTitle: window,
            secureFieldActive: false,
            isExcluded: false,
            axTrusted: true,
            updatedAt: Date()
        )
    }
}

/// Suites that read or write Conduit state files (AppSupportJSON, UserDefaults) nest here
/// so they run one at a time and cannot race on the shared files.
@Suite(.serialized) struct StatefulTests {}
