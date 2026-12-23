import Foundation

public final class Search {
    private let store: SessionStore
    public init(store: SessionStore) { self.store = store }

    /// Finds sessions containing every word of `q`; the last word may be incomplete.
    public func query(_ q: String, limit: Int) throws -> [SearchResult] {
        guard let match = Self.matchExpression(q) else { return [] }
        return try store.search(match: match, limit: limit)
    }

    /// Quotes each word, so characters like `-`, `:` or `"` are text and not FTS5 syntax.
    static func matchExpression(_ q: String) -> String? {
        let words = q.split(whereSeparator: \.isWhitespace).filter { $0.contains { $0.isLetter || $0.isNumber } }
        guard !words.isEmpty else { return nil }
        return words.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " ") + "*"
    }
}
