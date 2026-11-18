import Foundation

/// Answers a question about open tabs from a snapshot that has already passed consent and exclusion.
/// Does not talk to a browser or a model. A sentence that is not tied to a read tab is not shown.
public enum TabGrounding {
    public static let unknown = "I can't know that from the open tabs."
    public static let unread = "I can't know that from the open tabs, because none have been read."
    public static let refused = "I can't answer that from the open tabs, because the reply was not tied to a tab that was read."

    private static let stopwords: Set<String> = [
        "what", "whats", "open", "tabs", "tab", "about", "this", "that", "role", "with", "from",
        "the", "and", "for", "are", "you", "my", "browser", "there", "have", "does", "tell",
    ]

    /// True when the owner is asking about tabs that are open, not about some other use of the word.
    public static func asksAboutOpenTabs(_ question: String) -> Bool {
        let q = question.lowercased()
        guard q.contains("tab") else { return false }
        return q.contains("open") || q.contains("browser") || q.contains("in my")
    }

    /// nil when this is not a tab question, so the caller keeps the normal chat path.
    public static func answer(question: String, snapshot: TabSnapshot?) -> String? {
        guard asksAboutOpenTabs(question) else { return nil }
        guard let snapshot, !snapshot.tabs.isEmpty else { return unread }
        let words = contentWords(question)
        let matched = snapshot.tabs.filter { tab in
            words.isEmpty || words.contains { word in
                tab.title.lowercased().contains(word) || tab.url.lowercased().contains(word)
                    || (tab.isFront && snapshot.frontPageText?.lowercased().contains(word) == true)
            }
        }
        guard !matched.isEmpty else { return unknown }
        var lines = matched.map { "\($0.title) — \($0.url)" }
        if let front = matched.first(where: \.isFront), let text = snapshot.frontPageText, !text.isEmpty {
            let quote = String(text.prefix(160)).replacingOccurrences(of: "\n", with: " ")
            lines.append("The front tab says: \(quote) (\(front.url))")
        }
        return lines.joined(separator: "\n")
    }

    /// Keeps an answer only when every sentence cites a URL from the snapshot, or is the honest unknown form.
    public static func review(answer: String, snapshot: TabSnapshot?) -> String {
        let allowed = Set(snapshot?.tabs.map(\.url) ?? [])
        let sentences = answer.split(separator: "\n").map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        guard !sentences.isEmpty else { return refused }
        for sentence in sentences {
            if sentence == unknown || sentence == unread || sentence == refused { continue }
            if allowed.filter({ sentence.contains($0) }).isEmpty { return refused }
            if containsForeignURL(sentence, allowed: allowed) { return refused }
        }
        return answer
    }

    private static func containsForeignURL(_ sentence: String, allowed: Set<String>) -> Bool {
        var rest = sentence
        while let range = rest.range(of: "https://") ?? rest.range(of: "http://") {
            let tail = rest[range.lowerBound...]
            let end = tail.firstIndex(where: { $0.isWhitespace || $0 == ")" || $0 == "]" || $0 == "," }) ?? tail.endIndex
            let url = String(tail[..<end]).trimmingCharacters(in: CharacterSet(charactersIn: ".)"))
            if !allowed.contains(url) { return true }
            rest = String(tail[end...])
        }
        return false
    }

    private static func contentWords(_ question: String) -> [String] {
        question.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter {
            $0.count >= 4 && !stopwords.contains($0)
        }
    }
}
