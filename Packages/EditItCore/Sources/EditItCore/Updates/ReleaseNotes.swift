import Foundation

/// The files in `docs/release-notes`, one per version, which also ship inside the app.
public enum ReleaseNotes {
    /// The new features' names: the bold starts of the list items under "What's new".
    public static func headlines(in markdown: String) -> [String] {
        var result: [String] = [], isNew = false
        for line in markdown.components(separatedBy: "\n") {
            if line.hasPrefix("#") {
                isNew = line.lowercased().replacingOccurrences(of: "’", with: "'").contains("what's new")
            } else if isNew, line.hasPrefix("- **"), let end = line.range(of: "**", range: line.index(line.startIndex, offsetBy: 4)..<line.endIndex) {
                let name = line[line.index(line.startIndex, offsetBy: 4)..<end.lowerBound]
                result.append(name.replacingOccurrences(of: "`", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " :.")))
            }
        }
        return result
    }

    /// The versions after `old` up to `new`, newest first. `files` are names like "v1.2.0.md".
    public static func versions(in files: [String], after old: String, upTo new: String) -> [String] {
        files.filter { $0.hasPrefix("v") && $0.hasSuffix(".md") }.map { String($0.dropFirst().dropLast(3)) }
            .filter { isNewer($0, than: old) && !isNewer($0, than: new) }
            .sorted { isNewer($0, than: $1) }
    }

    public static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }
}
