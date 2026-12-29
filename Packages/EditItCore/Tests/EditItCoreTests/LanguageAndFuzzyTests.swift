import Foundation
import Testing
@testable import EditItCore

@Suite struct LanguageTests {
    @Test(arguments: [
        ("main.py", "python"), ("App.tsx", "tsx"), ("index.ts", "typescript"), ("README.md", "markdown"),
        ("Dockerfile", "dockerfile"), ("Dockerfile.dev", "dockerfile"), (".env.local", "ini"),
        ("lib.rs", "rust"), ("notes.txt", "plaintext"), ("Cargo.toml", "toml"), ("data.json", "json"),
    ])
    func detectsByName(_ name: String, _ id: String) {
        #expect(LanguageRegistry.detect(fileName: name).id == id)
    }

    @Test func detectsByShebang() {
        #expect(LanguageRegistry.detect(fileName: "run", firstLine: "#!/usr/bin/env python3").id == "python")
        #expect(LanguageRegistry.detect(fileName: "run", firstLine: "#!/bin/zsh").id == "shell")
        #expect(LanguageRegistry.detect(fileName: "run", firstLine: "hello").id == "plaintext")
    }

    @Test func search() {
        #expect(LanguageRegistry.search("pyth").first?.id == "python")
        #expect(LanguageRegistry.search("").count == LanguageRegistry.all.count)
    }
}

@Suite struct RecentLanguagesTests {
    @Test func keepsTheLastFourNewestFirst() {
        var recent = RecentLanguages()
        for id in ["json", "python", "rust", "swift", "python", "markdown"] { recent.add(id) }
        #expect(recent.ids == ["markdown", "python", "swift", "rust"])
        #expect(recent.languages.map(\.id) == recent.ids)
    }

    @Test func survivesSavingAndUnknownLanguages() throws {
        let recent = RecentLanguages(ids: ["json", "gone"])
        let copy = try JSONDecoder().decode(RecentLanguages.self, from: JSONEncoder().encode(recent))
        #expect(copy == recent)
        #expect(copy.languages.map(\.id) == ["json"])
    }
}

@Suite struct FuzzyMatcherTests {
    @Test func subsequence() {
        #expect(FuzzyMatcher.score(query: "edc", candidate: "EditorController") != nil)
        #expect(FuzzyMatcher.score(query: "xyz", candidate: "EditorController") == nil)
        #expect(FuzzyMatcher.score(query: "", candidate: "anything") == 0)
    }

    @Test func wordStartsWin() {
        let items = ["toggle line comment", "go to line", "lowercase"]
        #expect(FuzzyMatcher.rank(items, query: "gtl", text: { $0 }).first == "go to line")
        #expect(FuzzyMatcher.rank(items, query: "", text: { $0 }) == items)
    }
}

@Suite struct SettingsDecodingTests {
    @Test func missingAndInvalidKeysFallBackToDefaults() throws {
        let json = #"{"fontSize": 16, "appearance": "purple", "tabSize": "four", "unknownKey": true}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.fontSize == 16)
        #expect(settings.appearance == .system)
        #expect(settings.tabSize == AppSettings().tabSize)
        #expect(settings.restoreSession)
    }

    @Test func roundTrip() throws {
        var settings = AppSettings()
        settings.markdownMode = .split
        settings.wrapMode = .always
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data) == settings)
    }

    @Test func onlySomeSettingsChangeTheText() {
        let old = AppSettings()
        var new = old
        new.playerPlace = .floating
        new.markdownMode = .split
        #expect(new.looksLike(old))
        new.fontSize += 1
        #expect(!new.looksLike(old))
    }

    @Test func emptyObject() throws {
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)) == AppSettings())
    }
}
