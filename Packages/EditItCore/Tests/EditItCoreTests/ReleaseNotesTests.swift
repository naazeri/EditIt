import Foundation
import Testing
@testable import EditItCore

struct ReleaseNotesTests {
    @Test func headlinesAreTheNewFeaturesOnly() {
        let notes = """
        ### What's new
        Some words first.
        - **Automatic format**: paste Markdown and
          **bold** words go on here.
        - **`editit` command** for Terminal.
        - No name here.

        ### Fixed
        - **Selections**: no longer skip words.
        """
        #expect(ReleaseNotes.headlines(in: notes) == ["Automatic format", "editit command"])
        #expect(ReleaseNotes.headlines(in: "### What’s new\n- **One**") == ["One"])
        #expect(ReleaseNotes.headlines(in: "").isEmpty)
    }

    @Test func versionsAreThoseSinceTheLastOne() {
        let files = ["v1.2.0.md", "v1.10.0.md", "v1.2.1.md", "v1.3.0.md", ".DS_Store", "v2.0.0.md"]
        #expect(ReleaseNotes.versions(in: files, after: "1.2.0", upTo: "1.10.0") == ["1.10.0", "1.3.0", "1.2.1"])
        #expect(ReleaseNotes.versions(in: files, after: "1.3.0", upTo: "1.3.0").isEmpty)
        #expect(ReleaseNotes.versions(in: files, after: "1.10.0", upTo: "1.3.0").isEmpty)
    }

    /// Every version's notes give the dialog something to show, or have nothing new.
    @Test func shippedNotesHaveHeadlines() throws {
        let folder = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../docs/release-notes").standardized
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "md" {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("What's new") || !ReleaseNotes.headlines(in: text).isEmpty, "\(file.lastPathComponent)")
        }
    }
}
