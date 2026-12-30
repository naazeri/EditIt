import Foundation

/// A file type the editor knows: how to recognise it, how to comment in it and which
/// Tree-sitter grammar (if any) colours it.
public struct Language: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let extensions: [String]
    /// Exact file names, compared case-insensitively (Dockerfile, Makefile, .bashrc).
    public let fileNames: [String]
    /// Interpreter names found on a `#!` first line (python3, bash, node).
    public let interpreters: [String]
    public let lineComment: String?
    public let blockComment: (open: String, close: String)?
    /// Tree-sitter grammar id (the `tree_sitter_<id>` symbol), nil for no highlighting.
    public let grammar: String?
    /// Prose wraps at the window edge by default; code does not.
    public let isProse: Bool

    public init(
        id: String, name: String, extensions: [String] = [], fileNames: [String] = [], interpreters: [String] = [],
        lineComment: String? = nil, blockComment: (String, String)? = nil, grammar: String? = nil, isProse: Bool = false
    ) {
        self.id = id
        self.name = name
        self.extensions = extensions
        self.fileNames = fileNames
        self.interpreters = interpreters
        self.lineComment = lineComment
        self.blockComment = blockComment.map { (open: $0.0, close: $0.1) }
        self.grammar = grammar
        self.isProse = isProse
    }

    public static func == (a: Language, b: Language) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// Subtitles whose numbers and times are told from their text.
    public var isSubtitles: Bool { id == "srt" || id == "vtt" }
    /// Can be shown as Raw, Split or Preview.
    public var hasPreview: Bool { id == "markdown" || isSubtitles }
    /// Whether anything in its text gets a colour of its own.
    public var hasHighlighting: Bool { grammar != nil || isSubtitles }

    /// Short label for the status bar: the main extension (js, py, sh) or the name.
    public var shortLabel: String {
        if id == "plaintext" { return "txt" }
        return extensions.first ?? name
    }
}

public enum LanguageRegistry {
    public static let plainText = Language(id: "plaintext", name: "Plain Text", extensions: ["txt", "text"], isProse: true)

    public static let all: [Language] = [
        plainText,
        Language(id: "markdown", name: "Markdown", extensions: ["md", "markdown", "mdown", "mkd", "mdx"],
                 blockComment: ("<!--", "-->"), grammar: "markdown", isProse: true),
        Language(id: "javascript", name: "JavaScript", extensions: ["js", "mjs", "cjs"], interpreters: ["node", "deno", "bun"],
                 lineComment: "//", blockComment: ("/*", "*/"), grammar: "javascript"),
        Language(id: "jsx", name: "JavaScript JSX", extensions: ["jsx"],
                 lineComment: "//", blockComment: ("/*", "*/"), grammar: "javascript"),
        Language(id: "typescript", name: "TypeScript", extensions: ["ts", "mts", "cts"], interpreters: ["ts-node", "tsx"],
                 lineComment: "//", blockComment: ("/*", "*/"), grammar: "typescript"),
        Language(id: "tsx", name: "TypeScript JSX", extensions: ["tsx"],
                 lineComment: "//", blockComment: ("/*", "*/"), grammar: "tsx"),
        Language(id: "json", name: "JSON", extensions: ["json", "jsonc", "json5", "geojson", "webmanifest"],
                 fileNames: [".prettierrc", ".eslintrc", ".babelrc", "composer.lock"],
                 lineComment: "//", blockComment: ("/*", "*/"), grammar: "json"),
        Language(id: "python", name: "Python", extensions: ["py", "pyw", "pyi"], interpreters: ["python", "python2", "python3"],
                 lineComment: "#", grammar: "python"),
        Language(id: "shell", name: "Shell Script", extensions: ["sh", "bash", "zsh", "ksh", "command"],
                 fileNames: [".bashrc", ".bash_profile", ".zshrc", ".zprofile", ".zshenv", ".profile", ".bash_aliases"],
                 interpreters: ["sh", "bash", "zsh", "ksh", "dash"], lineComment: "#", grammar: "bash"),
        Language(id: "swift", name: "Swift", extensions: ["swift"], interpreters: ["swift"],
                 lineComment: "//", blockComment: ("/*", "*/"), grammar: "swift"),
        Language(id: "rust", name: "Rust", extensions: ["rs"], lineComment: "//", blockComment: ("/*", "*/"), grammar: "rust"),
        Language(id: "go", name: "Go", extensions: ["go"], lineComment: "//", blockComment: ("/*", "*/"), grammar: "go"),
        Language(id: "c", name: "C", extensions: ["c", "h"], lineComment: "//", blockComment: ("/*", "*/"), grammar: "c"),
        Language(id: "cpp", name: "C++", extensions: ["cpp", "cc", "cxx", "c++", "hpp", "hh", "hxx", "h++", "ipp", "mm", "m"],
                 lineComment: "//", blockComment: ("/*", "*/"), grammar: "cpp"),
        Language(id: "html", name: "HTML", extensions: ["html", "htm", "xhtml", "vue", "svelte"],
                 blockComment: ("<!--", "-->"), grammar: "html"),
        Language(id: "css", name: "CSS", extensions: ["css", "scss", "less"],
                 blockComment: ("/*", "*/"), grammar: "css"),
        Language(id: "yaml", name: "YAML", extensions: ["yaml", "yml"], fileNames: [".clang-format"],
                 lineComment: "#", grammar: "yaml"),
        Language(id: "toml", name: "TOML", extensions: ["toml"], fileNames: ["Cargo.lock", "Pipfile", "poetry.lock"],
                 lineComment: "#", grammar: "toml"),
        Language(id: "sql", name: "SQL", extensions: ["sql", "psql", "mysql"], lineComment: "--", blockComment: ("/*", "*/"), grammar: "sql"),
        Language(id: "xml", name: "XML", extensions: ["xml", "plist", "svg", "xsd", "xsl", "xslt", "csproj", "xib", "storyboard", "entitlements"],
                 blockComment: ("<!--", "-->"), grammar: "xml"),
        Language(id: "dockerfile", name: "Dockerfile", extensions: ["dockerfile", "containerfile"],
                 fileNames: ["Dockerfile", "Containerfile"], lineComment: "#", grammar: "dockerfile"),
        Language(id: "ini", name: "INI / Config", extensions: ["ini", "cfg", "conf", "properties", "editorconfig", "gitconfig", "env", "desktop", "service"],
                 fileNames: [".editorconfig", ".gitconfig", ".npmrc", ".env", ".flake8", "setup.cfg", "tox.ini"],
                 lineComment: "#", grammar: "ini"),
        // Recognised for comments and the language list, without highlighting.
        Language(id: "ruby", name: "Ruby", extensions: ["rb", "rake", "gemspec"], fileNames: ["Gemfile", "Rakefile", "Podfile"],
                 interpreters: ["ruby"], lineComment: "#"),
        Language(id: "php", name: "PHP", extensions: ["php", "phtml"], interpreters: ["php"], lineComment: "//", blockComment: ("/*", "*/")),
        Language(id: "java", name: "Java", extensions: ["java"], lineComment: "//", blockComment: ("/*", "*/")),
        Language(id: "kotlin", name: "Kotlin", extensions: ["kt", "kts"], lineComment: "//", blockComment: ("/*", "*/")),
        Language(id: "csharp", name: "C#", extensions: ["cs"], lineComment: "//", blockComment: ("/*", "*/")),
        Language(id: "dart", name: "Dart", extensions: ["dart"], lineComment: "//", blockComment: ("/*", "*/")),
        Language(id: "lua", name: "Lua", extensions: ["lua"], interpreters: ["lua"], lineComment: "--", blockComment: ("--[[", "]]")),
        Language(id: "perl", name: "Perl", extensions: ["pl", "pm"], interpreters: ["perl"], lineComment: "#"),
        Language(id: "r", name: "R", extensions: ["r"], interpreters: ["Rscript"], lineComment: "#"),
        Language(id: "makefile", name: "Makefile", extensions: ["mk", "mak"], fileNames: ["Makefile", "makefile", "GNUmakefile"], lineComment: "#"),
        Language(id: "powershell", name: "PowerShell", extensions: ["ps1", "psm1"], lineComment: "#", blockComment: ("<#", "#>")),
        Language(id: "fish", name: "Fish", extensions: ["fish"], interpreters: ["fish"], lineComment: "#"),
        Language(id: "diff", name: "Diff", extensions: ["diff", "patch"]),
        Language(id: "csv", name: "CSV", extensions: ["csv", "tsv"], isProse: false),
        Language(id: "log", name: "Log", extensions: ["log"], isProse: true),
        Language(id: "gitignore", name: "Ignore File", extensions: ["gitignore", "dockerignore", "npmignore"],
                 fileNames: [".gitignore", ".dockerignore", ".npmignore", ".gitattributes"], lineComment: "#"),
        Language(id: "graphql", name: "GraphQL", extensions: ["graphql", "gql"], lineComment: "#"),
        Language(id: "latex", name: "LaTeX", extensions: ["tex", "sty", "cls", "bib"], lineComment: "%", isProse: true),
        Language(id: "rst", name: "reStructuredText", extensions: ["rst"], isProse: true),
        Language(id: "srt", name: "Subtitles", extensions: ["srt"], isProse: true),
        Language(id: "vtt", name: "Subtitles (WebVTT)", extensions: ["vtt"], isProse: true),
        Language(id: "ass", name: "Subtitles (ASS)", extensions: ["ass", "ssa"], isProse: true),
    ]

    private static let byID: [String: Language] = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    private static let byExtension: [String: Language] = {
        var map: [String: Language] = [:]
        for language in all { for ext in language.extensions where map[ext] == nil { map[ext] = language } }
        return map
    }()
    private static let byFileName: [String: Language] = {
        var map: [String: Language] = [:]
        for language in all { for name in language.fileNames { map[name.lowercased()] = language } }
        return map
    }()
    private static let byInterpreter: [String: Language] = {
        var map: [String: Language] = [:]
        for language in all { for name in language.interpreters where map[name] == nil { map[name] = language } }
        return map
    }()

    public static func language(id: String) -> Language? { byID[id] }

    /// Detects the language from the file name and, failing that, a `#!` first line.
    public static func detect(fileName: String, firstLine: Substring? = nil) -> Language {
        let lower = fileName.lowercased()
        if let match = byFileName[lower] { return match }
        // Dockerfile.dev, Makefile.inc, .env.local
        if lower.hasPrefix("dockerfile") || lower.hasPrefix("containerfile") { return byID["dockerfile"]! }
        if lower.hasPrefix(".env") { return byID["ini"]! }
        if let dot = lower.lastIndex(of: "."), dot != lower.startIndex || lower.count > 1 {
            let ext = String(lower[lower.index(after: dot)...])
            if !ext.isEmpty, let match = byExtension[ext] { return match }
        }
        if let firstLine, let match = fromShebang(firstLine) { return match }
        return plainText
    }

    /// `#!/usr/bin/env python3` → Python, `#!/bin/zsh` → Shell.
    public static func fromShebang(_ line: Substring) -> Language? {
        guard line.hasPrefix("#!") else { return nil }
        let words = line.dropFirst(2).split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard var program = words.first.map({ String($0.split(separator: "/").last ?? $0) }) else { return nil }
        if program == "env" {
            guard let next = words.dropFirst().first(where: { !$0.hasPrefix("-") }) else { return nil }
            program = String(next)
        }
        if let match = byInterpreter[program] { return match }
        // python3.12, ruby2.7
        let base = String(program.prefix(while: { !$0.isNumber && $0 != "." }))
        return byInterpreter[base]
    }

    /// For the language picker: names and extensions matching every word of the query.
    public static func search(_ query: String) -> [Language] {
        let sorted = all.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return sorted }
        return sorted
            .map { language -> (Language, Int) in
                let haystack = ([language.name, language.id] + language.extensions).joined(separator: " ")
                return (language, FuzzyMatcher.score(query: trimmed, candidate: haystack) ?? -1)
            }
            .filter { $0.1 >= 0 }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }
}
