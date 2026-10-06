import Foundation
import os

public enum ConduitLog {
    private static let logger = Logger(subsystem: "ai.conduit.app", category: "app")

    public static func info(_ message: String) {
        logger.info("\(redact(message), privacy: .public)")
    }

    public static func error(_ message: String) {
        logger.error("\(redact(message), privacy: .public)")
    }

    private static let secretRegexes: [NSRegularExpression] = [
        #"sk-[A-Za-z0-9_\-]{10,}"#,
        #"AIza[0-9A-Za-z_\-]{10,}"#,
        #"(?i)bearer\s+[A-Za-z0-9\-._~+/]+=*"#,
        #"(?i)api[_-]?key[\"']?\s*[:=]\s*[\"']?[^\"'\s,]+"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    public static func redact(_ message: String) -> String {
        var out = message
        let patterns = [
            #"sk-[A-Za-z0-9_\-]{10,}"#,
            #"AIza[0-9A-Za-z_\-]{10,}"#,
            #"(?i)bearer\s+[A-Za-z0-9\-._~+/]+=*"#,
            #"(?i)api[_-]?key[\"']?\s*[:=]\s*[\"']?[^\"'\s,]+[\"']?"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(out.startIndex..., in: out)
                out = regex.stringByReplacingMatches(in: out, range: range, withTemplate: "[REDACTED]")
            }
        }
        return out
    }
}
