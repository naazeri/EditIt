import AppKit
import EditItCore

/// Command palette, Quick Open, Go to Line and the status-bar pickers.
extension EditorWindowController {
    @objc func commandPalette(_ sender: Any?) {
        guard let window else { return }
        let commands = Self.menuCommands()
        PalettePanel.show(in: window, placeholder: "Type a command") { query in
            FuzzyMatcher.rank(commands, query: query) { $0.title }
        }
    }

    /// Every enabled menu command, with its path and shortcut.
    private static func menuCommands() -> [PaletteItem] {
        guard let menu = NSApp.mainMenu else { return [] }
        var result: [PaletteItem] = []
        func walk(_ menu: NSMenu, path: [String]) {
            menu.update()
            for item in menu.items where !item.isSeparatorItem && !item.isHidden {
                if let submenu = item.submenu {
                    if submenu === NSApp.servicesMenu { continue }
                    walk(submenu, path: path + [item.title])
                } else if let action = item.action, item.isEnabled {
                    let title = item.title.components(separatedBy: "   ").first ?? item.title
                    let shortcut = shortcutLabel(item)
                    let target = item.target
                    let group = path.dropFirst().joined(separator: " ▸ ")
                    result.append(PaletteItem(title: (path.first.map { $0 + ": " } ?? "") + title,
                                              subtitle: group.isEmpty ? nil : group, trailing: shortcut) {
                        NSApp.sendAction(action, to: target, from: item)
                    })
                }
            }
        }
        for top in menu.items {
            guard let submenu = top.submenu else { continue }
            walk(submenu, path: [top.title == "EditIt" ? "App" : top.title])
        }
        return result
    }

    private static func shortcutLabel(_ item: NSMenuItem) -> String? {
        if let range = item.title.range(of: "   ") { return String(item.title[range.upperBound...]) }
        guard !item.keyEquivalent.isEmpty else { return nil }
        var label = ""
        let flags = item.keyEquivalentModifierMask
        if flags.contains(.control) { label += "⌃" }
        if flags.contains(.option) { label += "⌥" }
        if flags.contains(.shift) { label += "⇧" }
        if flags.contains(.command) { label += "⌘" }
        switch item.keyEquivalent {
        case "\r": label += "↩"
        case String(Character(UnicodeScalar(NSUpArrowFunctionKey)!)): label += "↑"
        case String(Character(UnicodeScalar(NSDownArrowFunctionKey)!)): label += "↓"
        default: label += item.keyEquivalent.uppercased()
        }
        return label
    }

    // MARK: Quick Open

    @objc func quickOpen(_ sender: Any?) {
        guard let window else { return }
        let app = AppDelegate.shared!
        var seen = Set<String>()
        var entries: [(name: String, path: String?, document: Document?, window: EditorWindowController?)] = []
        for controller in [self] + app.windows.filter({ $0 !== self }) {
            for document in controller.documents {
                if let path = document.fileURL?.path { seen.insert(path) }
                entries.append((document.displayName, document.fileURL?.path, document, controller))
            }
        }
        for path in AppState.shared.recentPaths where !seen.contains(path) {
            entries.append(((path as NSString).lastPathComponent, path, nil, nil))
        }
        PalettePanel.show(in: window, placeholder: "Search open and recent files by name") { [weak self] query in
            let ranked = FuzzyMatcher.rank(entries, query: query) { $0.name + " " + ($0.path ?? "") }
            return ranked.map { entry in
                let folder = entry.path.map { (($0 as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath }
                return PaletteItem(title: entry.name, subtitle: folder, trailing: entry.document != nil ? "open" : nil) {
                    if let document = entry.document, let controller = entry.window,
                       let index = controller.documents.firstIndex(where: { $0 === document }) {
                        controller.showWindow(nil)
                        controller.select(index)
                    } else if let path = entry.path {
                        guard FileManager.default.fileExists(atPath: path) else { NSSound.beep(); return }
                        self?.open([URL(fileURLWithPath: path)])
                    }
                }
            }
        }
    }

    // MARK: Go to Line

    @objc func goToLine(_ sender: Any?) { showGoToLine() }

    func showGoToLine() {
        guard let window, let document = activeDocument, document.isLoaded else { return }
        let count = document.lineIndex.lineCount
        let current = document.lineIndex.line(containing: editor.textView.selectedRange().location) + 1
        PalettePanel.show(in: window, placeholder: "Go to line (1–\(count)), or line:column") { [weak self] query in
            let parts = query.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard let line = parts.first ?? nil else {
                return [PaletteItem(title: "Current line: \(current). Type a line number between 1 and \(count).") {}]
            }
            let target = min(max(line, 1), count)
            let column = parts.count > 1 ? (parts[1] ?? 1) : 1
            return [PaletteItem(title: "Go to line \(target)" + (parts.count > 1 ? ", column \(column)" : "")) {
                self?.goTo(line: target, column: column)
            }]
        }
    }

    func goTo(line: Int, column: Int = 1) {
        guard let document = activeDocument else { return }
        let index = document.lineIndex
        let start = index.start(ofLine: line - 1)
        let end = line < index.lineCount ? index.start(ofLine: line) - 1 : document.storage.length
        let location = min(start + max(column - 1, 0), max(end, start))
        let range = NSRange(location: location, length: 0)
        editor.textView.setSelectedRange(range)
        editor.textView.scrollRangeToVisible(range)
        editor.textView.showFindIndicator(for: NSRange(location: start, length: max(end - start, 0)))
        window?.makeFirstResponder(editor.textView)
    }

    // MARK: Pickers

    @objc func languageModeAction(_ sender: Any?) { showLanguagePicker() }

    func showLanguagePicker() {
        guard let window, let document = activeDocument else { return }
        let detected = document.fileURL.map { LanguageRegistry.detect(fileName: $0.lastPathComponent) }
        PalettePanel.show(in: window, placeholder: "Select language mode") { [weak self] query in
            @MainActor func item(_ language: Language) -> PaletteItem {
                PaletteItem(title: language.name,
                            subtitle: language.extensions.prefix(4).map { "." + $0 }.joined(separator: " "),
                            trailing: language.grammar == nil ? nil : "highlighted",
                            isCurrent: language == document.language) { [weak self] in
                    self?.setLanguage(language)
                    AppState.shared.noteLanguage(language)
                }
            }
            // The last few picks come first, then the whole list as always.
            let recent = query.isEmpty ? AppState.shared.lastPickedLanguages.map(item) : []
            var items: [PaletteItem] = []
            if document.languageOverridden, let detected, query.isEmpty {
                items.append(PaletteItem(title: "Auto Detect", subtitle: detected.name) { [weak self] in
                    document.languageOverridden = false
                    AppState.shared.updateFileState(for: document.fileURL) { $0.languageID = nil }
                    self?.setLanguage(detected)
                    document.languageOverridden = false
                    AppState.shared.updateFileState(for: document.fileURL) { $0.languageID = nil }
                })
            }
            items += LanguageRegistry.search(query).map(item)
            if !recent.isEmpty, !items.isEmpty { items[0].startsGroup = true }
            return recent + items
        }
    }

    @objc func reopenWithEncodingAction(_ sender: Any?) { showEncodingList(reopen: true) }
    @objc func saveWithEncodingAction(_ sender: Any?) { showEncodingList(reopen: false) }
    @objc func lineEndingAction(_ sender: Any?) { showLineEndingPicker() }

    func showEncodingPicker() {
        guard let window, let document = activeDocument else { return }
        PalettePanel.show(in: window, placeholder: "Select action") { [weak self] _ in
            var items = [PaletteItem(title: "Save with Encoding", subtitle: document.encoding.label) { self?.showEncodingList(reopen: false) }]
            if document.fileURL != nil {
                items.insert(PaletteItem(title: "Reopen with Encoding", subtitle: document.encoding.label) { self?.showEncodingList(reopen: true) }, at: 0)
            }
            return items
        }
    }

    private func showEncodingList(reopen: Bool) {
        guard let window, let document = activeDocument else { return }
        PalettePanel.show(in: window, placeholder: reopen ? "Reopen with encoding" : "Save with encoding") { [weak self] query in
            let encodings = FuzzyMatcher.rank(TextEncoding.common, query: query) { $0.label }
            return encodings.map { encoding in
                PaletteItem(title: encoding.label, isCurrent: encoding == document.encoding) {
                    if reopen { self?.reopen(with: encoding) } else { self?.save(with: encoding) }
                }
            }
        }
    }

    func showLineEndingPicker() {
        guard let window, let document = activeDocument else { return }
        PalettePanel.show(in: window, placeholder: "Select end of line sequence") { [weak self] _ in
            LineEnding.allCases.map { ending in
                PaletteItem(title: ending.label, subtitle: ending.title, isCurrent: ending == document.lineEnding) {
                    self?.setLineEnding(ending)
                }
            }
        }
    }
}
