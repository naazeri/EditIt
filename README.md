<p align="center"><img src="docs/icon.png" width="128" alt="EditIt icon"></p>

# EditIt

A light, fast, native text editor for macOS, written in Swift and AppKit, made for Persian and English side by side.

<p align="center">
  <a href="https://github.com/naazeri/EditIt/blob/main/docs/images/read-aloud-persian.mp4"><img src="docs/images/read-aloud-persian.gif" width="880" alt="EditIt reads a Persian Markdown file aloud while a soft highlight follows the voice"></a>
  <br><em>Read Aloud in Persian. Click to watch it with sound.</em>
</p>

| Persian, right to left | English, text and preview side by side |
|---|---|
| <img src="docs/images/persian.png" alt="A Persian Markdown file in the dark theme, being read aloud"> | <img src="docs/images/english.png" alt="An English Markdown file in the light theme, with its preview beside it"> |

## Features

- **Instant**: opens in a blink, even after a force quit, and keeps running in the Dock with almost no memory
  after its last window closes.
- **Right-to-left text per tab** (⌘⇧R or the status-bar button): line numbers move to the right and the choice
  is remembered per file. Persian and Arabic text render with proper letter shapes in any font.
- **Automatic direction**: a text whose first word, or most words, are Persian or Arabic turns right to left by
  itself. Code files stay left to right, and a direction you set yourself always wins.
- **Syntax highlighting** with [Tree-sitter](https://tree-sitter.github.io) for 18 languages; each grammar loads
  only when a file needs it.
- **Format from the text**: paste Markdown, JSON, code and so on into an untitled tab, or open a file without an
  extension, and its format is set.
- **Markdown preview** in place (⌘⇧V, or Raw | Split | Preview in the bottom bar) or side by side (Split, ⌥⌘V, or
  ⌘- or ⌥-click on the other one), right-to-left aware. Settings can hide the Split button. Select all in the preview
  to delete the text or paste a new one over it. The palette in the bottom bar highlights `inline code` in it (off by
  default).
- **Read Aloud** (⌥⌘R, or the button in the bottom bar) in Persian, with the English words in it said in English,
  or in English. Select text and a round button reads just that. Pause, go back or forward (10 seconds, or
  as many as you set), keep the player in the bottom bar, floating or in a row of its own, and play it up to twice
  as fast with the voice's pitch kept. A soft highlight follows the voice through the text, in one of five styles or
  none. The voice is a separate 490 MB download, offered the first time, that you can pause or cancel; after that it
  works offline and your text never leaves the Mac.
- **Save as Audio** (View menu, right-click or the player) puts the whole text or the selection in a sound file:
  M4A, OGG or, with the `lame` command installed, MP3. It's made in the background, with its progress in the
  bottom bar.
- **Dictation** (⇧⌘D, or the microphone in the bottom bar): speak Persian or English and EditIt writes it at the
  cursor, with punctuation. It works offline with a separate 32 MB download; your voice never leaves the Mac.
- **Themes**: three light and three dark, following the system or fixed.
- **Tabs like a browser’s**: drag one along the strip to reorder it, out of the window to give it its own, or onto
  another window’s tabs to move it there.
- **Quit without questions** (Settings → General, off by default): unsaved changes, untitled tabs included, are there
  again next time, still unsaved. Closing a tab still asks.
- **Subtitles** (.srt, .vtt): numbers and times are dimmed, Preview shows only the text with its start times, and
  Read Aloud skips both.
- **VS Code shortcuts**, session restore, crash recovery, large-file mode and an `editit` command.

Requires an Apple Silicon Mac with macOS 26 or later.

## Install

Download the `.dmg` (or `.zip`) from the [latest release](https://github.com/naazeri/EditIt/releases/latest)
and drag **EditIt** to **Applications**. The app isn't notarized; if it doesn't open, run:

```bash
sudo xattr -d com.apple.quarantine /Applications/EditIt.app
```

EditIt checks for updates once a day, shows what changed and asks before installing (Install, Skip This Version,
Remind Me Later). After an update it lists the new features once; Help → What’s New
shows them again.

## Shortcuts

| Action | Keys |
|---|---|
| Command palette / Quick Open | ⌘⇧P / ⌘P |
| Find / Replace / Go to Line | ⌘F / ⌥⌘F / ⌃G |
| Toggle comment | ⌘/ |
| Move line up/down · Copy line down · Delete line | ⌥↑ ⌥↓ · ⇧⌥↓ · ⇧⌘K |
| Close tab · Reopen closed tab · Next tab | ⌘W · ⇧⌘T · ⌃Tab |
| Right-to-left | ⇧⌘R |
| Markdown or subtitle preview · Preview to the side | ⇧⌘V · ⌥⌘V or ⌘K V |
| Read aloud, or stop · Read the selection | ⌥⌘R · ⌥⇧⌘R |
| Pause or go on reading · Dictate | ⌥⌘P · ⇧⌘D |
| Word wrap | ⌥Z |
| Font size bigger / smaller / reset | ⌘+ / ⌘− / ⌘0 |

## Build from source

Needs Xcode 26+, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and [Rust](https://rustup.rs) (for the speech
engines; `scripts/build-speech.sh` tells how to keep Rust inside the `build` folder).

```bash
scripts/build.sh            # debug build, grammars and speech engines included
scripts/build.sh release    # signed release build, .dmg and .zip in build/
```

`scripts/build-grammars.sh --sizes` prints the size of each language grammar.
Unit tests: `cd Packages/EditItCore && swift test`.

## License

MIT. Grammars are under their own licenses (MIT), from the tree-sitter projects listed in `Grammars/grammars.txt`.
Read Aloud uses the [Pokka](https://github.com/bgub/pokka) voice and engine (Apache 2.0).
Dictation uses [TinyASR](https://github.com/dkaraush/tinyasr), so its engine, the separate program `editit-listen`
(source in [Speech/editit-listen](Speech/editit-listen)), is under the GPL 3.0 or later. Details: [Speech/LICENSES.md](Speech/LICENSES.md).
