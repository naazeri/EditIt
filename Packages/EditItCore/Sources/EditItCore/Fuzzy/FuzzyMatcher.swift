import Foundation

/// Subsequence matching for the command palette and Quick Open: every query character must appear
/// in order. Matches at word starts and runs of consecutive characters score higher.
public enum FuzzyMatcher {
    /// nil when the query doesn't match; higher is better.
    public static func score(query: String, candidate: String) -> Int? {
        let q = Array(query.lowercased().filter { $0 != " " })
        guard !q.isEmpty else { return 0 }
        let c = Array(candidate)
        let lower = Array(candidate.lowercased())
        guard lower.count == c.count else { return simpleScore(q, Array(candidate.lowercased())) }

        var score = 0
        var qi = 0
        var previousMatch = -2
        var firstMatch = -1
        for i in 0..<lower.count where qi < q.count {
            guard lower[i] == q[qi] else { continue }
            var bonus = 1
            if i == previousMatch + 1 { bonus += 5 }
            if i == 0 { bonus += 8 } else {
                let before = c[i - 1]
                if before == " " || before == "/" || before == "_" || before == "-" || before == "." || before == ":" {
                    bonus += 6
                } else if c[i].isUppercase && before.isLowercase {
                    bonus += 5
                }
            }
            if firstMatch < 0 { firstMatch = i }
            score += bonus
            previousMatch = i
            qi += 1
        }
        guard qi == q.count else { return nil }
        // Prefer shorter candidates and earlier first matches.
        return score * 10 - firstMatch - c.count / 4
    }

    private static func simpleScore(_ q: [Character], _ c: [Character]) -> Int? {
        var qi = 0
        for ch in c where qi < q.count && ch == q[qi] { qi += 1 }
        return qi == q.count ? 1 : nil
    }

    /// The candidates that match, best first; ties keep their original order.
    public static func rank<T>(_ items: [T], query: String, text: (T) -> String) -> [T] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return items }
        return items.enumerated()
            .compactMap { index, item in score(query: query, candidate: text(item)).map { (item, $0, index) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }
            .map(\.0)
    }
}
