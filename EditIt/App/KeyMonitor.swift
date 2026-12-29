import AppKit

/// Shortcuts menus can't carry: ⌃Tab / ⌃⇧Tab to switch tabs (AppKit uses ⌃Tab for focus),
/// and the ⌘K chord (⌘K V: Markdown preview to the side).
final class KeyMonitor {
    private var monitor: Any?
    private var chordStarted: Date?

    init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            nonisolated(unsafe) let event = event
            let consumed = MainActor.assumeIsolated { self?.consumes(event) ?? false }
            return consumed ? nil : event
        }
    }

    private func consumes(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard let window = NSApp.keyWindow?.windowController as? EditorWindowController else { return false }
        if event.keyCode == 48, flags.contains(.control) {  // Tab
            if flags.contains(.shift) { window.selectPreviousTab() } else { window.selectNextTab() }
            return true
        }
        if let started = chordStarted {
            chordStarted = nil
            if Date().timeIntervalSince(started) < 2 {
                if Self.key(event, is: "v", at: 9) {
                    window.toggleMarkdownPreview(split: true)
                    return true
                }
            }
        }
        if flags == .command, Self.key(event, is: "k", at: 40) {
            chordStarted = Date()
            return true
        }
        return false
    }

    /// Whether it's this letter's key; with a layout like Persian, the one where the letter usually is.
    private static func key(_ event: NSEvent, is letter: String, at code: UInt16) -> Bool {
        let typed = event.charactersIgnoringModifiers?.lowercased() ?? ""
        return typed == letter || event.keyCode == code && !typed.allSatisfy(\.isASCII)
    }
}
