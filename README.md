<p align="center"><img src="docs/icon.png" width="128" alt="EditIt icon"></p>

# EditIt

A light, fast, native text editor for macOS, written in Swift and AppKit.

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
- **Markdown preview** in place (⌘⇧V, or Raw | Preview in the bottom bar) or side by side (⌘K V), right-to-left
  aware. Select all in the preview to delete the text or paste a new one over it.
- **Themes**: three light and three dark, following the system or fixed.
- **VS Code shortcuts**, tabs, session restore, crash recovery, large-file mode and an `editit` command.

Requires an Apple Silicon Mac with macOS 26 or later.

## Install

Download the `.dmg` (or `.zip`) from the [latest release](https://github.com/naazeri/EditIt/releases/latest)
and drag **EditIt** to **Applications**. The app isn't notarized; if it doesn't open, run:

```bash
sudo xattr -d com.apple.quarantine /Applications/EditIt.app
```

EditIt checks for updates once a day and asks before installing (Install, Skip This Version, Remind Me Later).

## Shortcuts

| Action | Keys |
|---|---|
| Command palette / Quick Open | ⌘⇧P / ⌘P |
| Find / Replace / Go to Line | ⌘F / ⌥⌘F / ⌃G |
| Toggle comment | ⌘/ |
| Move line up/down · Copy line down · Delete line | ⌥↑ ⌥↓ · ⇧⌥↓ · ⇧⌘K |
| Close tab · Reopen closed tab · Next tab | ⌘W · ⇧⌘T · ⌃Tab |
| Right-to-left | ⇧⌘R |
| Markdown preview · Preview to the side | ⇧⌘V · ⌘K V |
| Word wrap | ⌥Z |
| Font size bigger / smaller / reset | ⌘+ / ⌘− / ⌘0 |

## Build from source

Needs Xcode 26+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
scripts/build.sh            # debug build, grammars included
scripts/build.sh release    # signed release build, .dmg and .zip in build/
```

`scripts/build-grammars.sh --sizes` prints the size of each language grammar.
Unit tests: `cd Packages/EditItCore && swift test`.

## License

MIT. Grammars are under their own licenses (MIT), from the tree-sitter projects listed in `Grammars/grammars.txt`.
