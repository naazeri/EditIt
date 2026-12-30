import AppKit
import EditItCore
import SwiftUI

/// The Settings window: a toolbar of panes, each a SwiftUI form bound to settings.json.
/// Built the first time it's opened; changes apply immediately.
@MainActor
final class SettingsWindowController: NSWindowController {
    init() {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.canPropagateSelectedChildViewControllerTitle = false
        func pane<Content: View>(_ title: String, _ symbol: String, _ content: Content) {
            let host = NSHostingController(rootView: content.frame(width: 500).fixedSize())
            host.sizingOptions = [.preferredContentSize]
            let item = NSTabViewItem(viewController: host)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        pane("General", "gearshape", GeneralPane())
        pane("Editor", "character.cursor.ibeam", EditorPane())
        pane("Appearance", "paintpalette", AppearancePane())
        pane("Files", "doc.text", FilesPane())
        pane("Speech", "waveform", SpeechPane())
        pane("Updates", "arrow.triangle.2.circlepath", UpdatesPane())
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("SettingsWindow")
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show() {
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}

// MARK: Model

/// Two-way bindings onto the settings store.
@MainActor
private final class SettingsModel: ObservableObject {
    static let shared = SettingsModel()
    let store = AppState.shared.settings

    func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(get: { self.store.value[keyPath: keyPath] },
                set: { newValue in self.store.update { $0[keyPath: keyPath] = newValue } })
    }
}

private struct Row<Content: View>: View {
    let note: String?
    @ViewBuilder let content: Content
    init(note: String? = nil, @ViewBuilder content: () -> Content) {
        self.note = note
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            content
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: Panes

private struct GeneralPane: View {
    @ObservedObject private var store = AppState.shared.settings
    private let model = SettingsModel.shared
    @State private var cliInstalled = CLIInstaller.isInstalled

    var body: some View {
        Form {
            Section {
                Row(note: "Off: start with an empty window (fresh start).") {
                    Toggle("Reopen files from last time on launch", isOn: model.binding(\.restoreSession))
                }
                Row(note: "EditIt quits without asking to save. Your changes are there again next time, still unsaved. Closing a tab still asks.") {
                    Toggle("Keep unsaved changes when quitting", isOn: model.binding(\.keepUnsavedChanges))
                }
                Row(note: "EditIt stays in the Dock with no windows open, so files open instantly.") {
                    Toggle("Keep running after the last window closes", isOn: model.binding(\.keepRunningAfterLastWindowClosed))
                }
            }
            Section("Command Line") {
                Row(note: cliInstalled ? "Installed at \(CLIInstaller.destination.path)." : "Open files from Terminal with: editit file.txt") {
                    HStack {
                        Text("editit command")
                        Spacer()
                        Button(cliInstalled ? "Reinstall" : "Install") {
                            CLIInstaller.install()
                            cliInstalled = CLIInstaller.isInstalled
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct EditorPane: View {
    @ObservedObject private var store = AppState.shared.settings
    private let model = SettingsModel.shared
    @State private var fonts = FontChoices.load()

    var body: some View {
        Form {
            Section("Font") {
                Picker("Font", selection: model.binding(\.fontName)) {
                    Text("System Monospaced").tag("")
                    Divider()
                    ForEach(fonts.monospaced, id: \.postScriptName) { Text($0.family).tag($0.postScriptName) }
                    Divider()
                    ForEach(fonts.proportional, id: \.postScriptName) { Text($0.family).tag($0.postScriptName) }
                }
                Row(note: "⌘+ and ⌘− zoom the editor; ⌘0 returns to this size.") {
                    Stepper(value: model.binding(\.fontSize), in: 6...72, step: 1) {
                        Text("Size: \(Int(store.value.fontSize)) pt")
                    }
                }
                Picker("Line spacing", selection: model.binding(\.lineSpacing)) {
                    Text("Compact (1.0)").tag(1.0)
                    Text("Normal (1.25)").tag(1.25)
                    Text("Relaxed (1.5)").tag(1.5)
                    Text("Double (2.0)").tag(2.0)
                }
            }
            Section("Display") {
                Toggle("Show line numbers", isOn: model.binding(\.showLineNumbers))
                Toggle("Highlight the current line", isOn: model.binding(\.highlightCurrentLine))
                Row(note: "⌥Z switches wrapping for the current file. Right-to-left text always wraps.") {
                    Picker("Word wrap", selection: model.binding(\.wrapMode)) {
                        Text("Prose only (text, Markdown)").tag(WrapMode.byLanguage)
                        Text("Always").tag(WrapMode.always)
                        Text("Never").tag(WrapMode.never)
                    }
                }
            }
            Section("Typing") {
                Picker("Tab width", selection: model.binding(\.tabSize)) {
                    ForEach([2, 3, 4, 8], id: \.self) { Text("\($0) spaces").tag($0) }
                }
                Toggle("Insert spaces when pressing Tab", isOn: model.binding(\.insertSpaces))
                Toggle("Keep indentation on new lines", isOn: model.binding(\.autoIndent))
            }
            Section("Saving") {
                Toggle("Trim trailing whitespace", isOn: model.binding(\.trimTrailingWhitespaceOnSave))
                Toggle("End files with a newline", isOn: model.binding(\.ensureFinalNewlineOnSave))
            }
        }
        .formStyle(.grouped)
    }
}

private struct AppearancePane: View {
    @ObservedObject private var store = AppState.shared.settings
    private let model = SettingsModel.shared

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: model.binding(\.appearance)) {
                    Text("Match System").tag(AppearanceMode.system)
                    Text("Light").tag(AppearanceMode.light)
                    Text("Dark").tag(AppearanceMode.dark)
                }
                .pickerStyle(.segmented)
                Picker("Light theme", selection: model.binding(\.lightTheme)) {
                    ForEach(Themes.light, id: \.id) { ThemeLabel(theme: $0).tag($0.id) }
                }
                Picker("Dark theme", selection: model.binding(\.darkTheme)) {
                    ForEach(Themes.dark, id: \.id) { ThemeLabel(theme: $0).tag($0.id) }
                }
            }
            Section("Syntax") {
                Row(note: "Colors code in 18 languages. Each file can override this from the status bar.") {
                    Toggle("Syntax highlighting", isOn: model.binding(\.syntaxHighlighting))
                }
                Toggle("Highlight `code` in the Markdown preview", isOn: model.binding(\.previewCodeHighlight))
            }
        }
        .formStyle(.grouped)
    }
}

private struct ThemeLabel: View {
    let theme: Theme
    var body: some View {
        Text(theme.name)
    }
}

private struct FilesPane: View {
    @ObservedObject private var store = AppState.shared.settings
    private let model = SettingsModel.shared

    var body: some View {
        Form {
            Section("Large Files") {
                Row(note: "Bigger files open read-only showing their first 1 MB, with a button to load the rest.") {
                    Stepper(value: model.binding(\.largeFileThresholdMB), in: 1...500, step: 5) {
                        Text("Partial open above \(store.value.largeFileThresholdMB) MB")
                    }
                }
            }
            Section("Markdown") {
                Row(note: "Changes whenever you switch views; this is how the next Markdown file opens.") {
                    Picker("Open Markdown files as", selection: model.binding(\.markdownMode)) {
                        Text("Source").tag(MarkdownMode.source)
                        Text("Preview").tag(MarkdownMode.preview)
                        Text("Source and preview side by side").tag(MarkdownMode.split)
                    }
                }
                Row(note: "⌘- or ⌥-click on Raw or Preview shows both side by side, with or without this button.") {
                    Toggle("Show the Split button in the bottom bar", isOn: model.binding(\.splitButton))
                }
            }
            Section("Subtitles") {
                Row(note: "Also changes whenever you switch views, for .srt and .vtt files.") {
                    Picker("Open subtitle files as", selection: model.binding(\.subtitleMode)) {
                        Text("Source").tag(MarkdownMode.source)
                        Text("Preview").tag(MarkdownMode.preview)
                        Text("Source and preview side by side").tag(MarkdownMode.split)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct SpeechPane: View {
    @ObservedObject private var store = AppState.shared.settings
    private let model = SettingsModel.shared

    var body: some View {
        Form {
            Section("Read Aloud") {
                DownloadRow(store: .voice, title: "Voice",
                            note: "Persian and English, by Pokka. It works offline: your text never leaves this Mac.")
                Row(note: "The voice keeps its pitch at every speed.") {
                    Picker("Speed", selection: Binding(get: { store.value.readAloudSpeed }, set: { SpeechController.shared.speed = $0 })) {
                        ForEach(AppSettings.readAloudSpeeds, id: \.self) { Text("\($0.formatted())×").tag($0) }
                    }
                }
                SecondsField(title: "Back button goes", value: model.binding(\.readAloudBack))
                SecondsField(title: "Forward button goes", value: model.binding(\.readAloudForward))
                Row(note: "In a narrow window it floats instead of sitting in the bottom bar. Drag it to move it.") {
                    Picker("Show the player", selection: model.binding(\.playerPlace)) {
                        ForEach(PlayerPlace.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                Row(note: "It moves along with the voice.") {
                    Picker("Show the place in the text with", selection: Binding(get: { store.value.readAloudMarker }, set: { SpeechController.shared.marker = $0 })) {
                        ForEach(ReadAloudMarker.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                Row(note: "⌥⌘R reads the whole text, ⌥⇧⌘R only what’s selected, ⌥⌘P pauses.") {
                    Toggle("Show a button next to selected text", isOn: model.binding(\.selectionReadButton))
                }
            }
            Section("Dictation") {
                DownloadRow(store: .dictation, title: "Dictation model",
                            note: "Persian and English, by TinyASR. It works offline: your voice never leaves this Mac and isn’t kept.")
                Row(note: "⇧⌘D turns the microphone on and off. What you say is written at the cursor.") {
                    Picker("Spoken language", selection: Binding(get: { DictationController.language }, set: { DictationController.shared.change(to: $0) })) {
                        ForEach(DictationText.Language.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
            Section {
                Link("Voice, model and engine licenses", destination: URL(string: "https://github.com/\(UpdateChecker.repository)/blob/main/Speech/LICENSES.md")!)
                    .font(.caption)
            }
        }
        .formStyle(.grouped)
    }
}

/// A number of seconds to type or step through.
private struct SecondsField: View {
    let title: String
    @Binding var value: Int

    var body: some View {
        let seconds = Binding(get: { value }, set: { value = AppSettings.clampSkip($0) })
        HStack {
            Text(title)
            Spacer()
            TextField(title, value: seconds, format: .number)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 44)
            Text("seconds").foregroundStyle(.secondary)
            Stepper(title, value: seconds, in: AppSettings.readAloudSkips).labelsHidden()
        }
    }
}

/// A speech model with its download, or Remove once it's here.
private struct DownloadRow: View {
    @ObservedObject var store: VoiceStore
    let title: String
    let note: String

    var body: some View {
        Row(note: store.failure ?? note) {
            HStack {
                Text("\(title) (\(store.sizeLabel))")
                Spacer()
                switch store.state {
                case .missing:
                    if store.hasPartial { Button("Discard") { store.remove() } }
                    Button(store.hasPartial ? "Continue Download" : "Download") { store.download() }
                case .downloading(let fraction), .paused(let fraction):
                    ProgressView(value: fraction).frame(width: 100)
                    Text("\(Int(fraction * 100))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
                    Button("Cancel") { store.cancel() }
                    if store.state == .paused(fraction) {
                        Button("Resume") { store.resume() }
                    } else {
                        Button("Pause") { store.pause() }
                    }
                case .ready:
                    Text("Installed").foregroundStyle(.secondary)
                    Button("Remove") { store.remove() }
                }
            }
        }
    }
}

private struct UpdatesPane: View {
    @ObservedObject private var store = AppState.shared.settings
    private let model = SettingsModel.shared

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        Form {
            Section {
                Toggle("Check for updates automatically", isOn: model.binding(\.checkForUpdates))
                Picker("Check", selection: model.binding(\.updateInterval)) {
                    Text("Daily").tag(UpdateInterval.daily)
                    Text("Weekly").tag(UpdateInterval.weekly)
                    Text("Monthly").tag(UpdateInterval.monthly)
                }
                .disabled(!store.value.checkForUpdates)
                Row(note: "EditIt always asks before installing: Install, Skip This Version, or Remind Me Later.") {
                    HStack {
                        Text("EditIt \(version)")
                        Spacer()
                        Button("Check Now") { AppDelegate.shared.checkForUpdates(nil) }
                            .disabled(!UpdateChecker.isConfigured)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Fonts

private struct FontChoice: Sendable {
    let family: String
    let postScriptName: String
}

private struct FontChoices {
    var monospaced: [FontChoice] = []
    var proportional: [FontChoice] = []

    /// Installed font families, fixed-width first. Hidden system families (".SF…") are skipped.
    static func load() -> FontChoices {
        var result = FontChoices()
        let manager = NSFontManager.shared
        for family in manager.availableFontFamilies where !family.hasPrefix(".") {
            guard let members = manager.availableMembers(ofFontFamily: family), !members.isEmpty else { continue }
            // The upright regular member if there is one.
            let regular = members.first { ($0[3] as? UInt).map { $0 & NSFontTraitMask.italicFontMask.rawValue == 0 } ?? true && ($0[2] as? Int) == 5 } ?? members[0]
            guard let name = regular[0] as? String else { continue }
            let choice = FontChoice(family: family, postScriptName: name)
            if NSFont(name: name, size: 12)?.isFixedPitch == true {
                result.monospaced.append(choice)
            } else {
                result.proportional.append(choice)
            }
        }
        return result
    }
}
