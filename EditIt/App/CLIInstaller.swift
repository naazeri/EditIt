import AppKit

/// Copies the `editit` launcher into ~/.local/bin (no administrator password needed).
enum CLIInstaller {
    static var destination: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/editit")
    }

    static var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: destination.path) }

    static var directoryInPath: Bool {
        let dir = destination.deletingLastPathComponent().path
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        // Apps don't inherit the shell PATH; check the usual shell profiles too.
        if path.split(separator: ":").contains(where: { $0 == dir || $0 == "~/.local/bin" }) { return true }
        let home = FileManager.default.homeDirectoryForCurrentUser
        for profile in [".zshrc", ".zprofile", ".bash_profile", ".bashrc", ".profile", ".zshenv"] {
            if let text = try? String(contentsOf: home.appendingPathComponent(profile), encoding: .utf8),
               text.contains(".local/bin") { return true }
        }
        return false
    }

    static func install() {
        guard let source = Bundle.main.url(forResource: "editit", withExtension: nil) else { return }
        let fm = FileManager.default
        let alert = NSAlert()
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.copyItem(at: source, to: destination)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
            alert.messageText = "The “editit” command is installed."
            var info = "Open files from Terminal with: editit file.txt\n\nInstalled at \(destination.path)."
            if !directoryInPath {
                info += "\n\n~/.local/bin isn't in your PATH yet. Add this line to ~/.zshrc:\nexport PATH=\"$HOME/.local/bin:$PATH\""
            }
            alert.informativeText = info
        } catch {
            alert.alertStyle = .warning
            alert.messageText = "The “editit” command couldn't be installed."
            alert.informativeText = error.localizedDescription
        }
        alert.runModal()
    }
}
