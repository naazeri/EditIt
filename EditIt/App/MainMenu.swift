import AppKit

/// The menu bar, built in code (no nib to load at launch). Shortcuts follow VS Code where macOS
/// doesn't already define them.
enum MainMenuBuilder {
    static func build() -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu(appMenu()))
        main.addItem(submenu(fileMenu()))
        main.addItem(submenu(editMenu()))
        main.addItem(submenu(viewMenu()))
        let window = windowMenu()
        main.addItem(submenu(window))
        NSApp.windowsMenu = window
        let help = helpMenu()
        main.addItem(submenu(help))
        NSApp.helpMenu = help
        return main
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func item(_ title: String, _ action: Selector?, _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        return item
    }

    private static func arrow(_ key: Int) -> String { String(Character(UnicodeScalar(key)!)) }

    private static func appMenu() -> NSMenu {
        let menu = NSMenu(title: "EditIt")
        menu.addItem(item("About EditIt", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        menu.addItem(item("Check for Updates…", #selector(AppDelegate.checkForUpdates(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(AppDelegate.showSettings(_:)), ","))
        menu.addItem(item("Install Command Line Tool…", #selector(AppDelegate.installCommandLineTool(_:))))
        menu.addItem(.separator())
        let services = NSMenu(title: "Services")
        NSApp.servicesMenu = services
        let servicesItem = item("Services", nil)
        servicesItem.submenu = services
        menu.addItem(servicesItem)
        menu.addItem(.separator())
        menu.addItem(item("Hide EditIt", #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Quit EditIt", #selector(NSApplication.terminate(_:)), "q"))
        return menu
    }

    private static func fileMenu() -> NSMenu {
        let menu = NSMenu(title: "File")
        menu.addItem(item("New Tab", #selector(AppDelegate.newDocument(_:)), "n"))
        menu.addItem(item("New Window", #selector(AppDelegate.newWindowAction(_:)), "n", [.command, .shift]))
        menu.addItem(item("Open…", #selector(AppDelegate.openDocument(_:)), "o"))
        let recent = item("Open Recent", nil)
        let recentMenu = NSMenu(title: "Open Recent")
        recentMenu.delegate = RecentMenuDelegate.shared
        recent.submenu = recentMenu
        menu.addItem(recent)
        menu.addItem(item("Quick Open…", #selector(EditorWindowController.quickOpen(_:)), "p"))
        menu.addItem(item("Reopen Closed Tab", #selector(AppDelegate.reopenClosedTab(_:)), "t", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Close Tab", #selector(EditorWindowController.closeTabAction(_:)), "w"))
        menu.addItem(item("Close Other Tabs", #selector(EditorWindowController.closeOtherTabsAction(_:)), "t", [.command, .option]))
        menu.addItem(item("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Save", #selector(EditorWindowController.saveDocument(_:)), "s"))
        menu.addItem(item("Save As…", #selector(EditorWindowController.saveDocumentAs(_:)), "s", [.command, .shift]))
        menu.addItem(item("Save All", #selector(EditorWindowController.saveAllAction(_:)), "s", [.command, .option]))
        menu.addItem(item("Revert to Saved", #selector(EditorWindowController.revertDocumentToSaved(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Reopen with Encoding…", #selector(EditorWindowController.reopenWithEncodingAction(_:))))
        menu.addItem(item("Save with Encoding…", #selector(EditorWindowController.saveWithEncodingAction(_:))))
        menu.addItem(item("Line Endings…", #selector(EditorWindowController.lineEndingAction(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Reveal in Finder", #selector(EditorWindowController.revealInFinder(_:))))
        menu.addItem(item("Copy Path", #selector(EditorWindowController.copyPath(_:)), "c", [.command, .option]))
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(item("Undo", Selector(("undo:")), "z"))
        menu.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        menu.addItem(.separator())

        let find = NSMenu(title: "Find")
        let findItem = item("Find…", #selector(NSTextView.performFindPanelAction(_:)), "f")
        findItem.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        find.addItem(findItem)
        let replace = item("Find and Replace…", #selector(NSTextView.performFindPanelAction(_:)), "f", [.command, .option])
        replace.tag = Int(NSTextFinder.Action.showReplaceInterface.rawValue)
        find.addItem(replace)
        let next = item("Find Next", #selector(NSTextView.performFindPanelAction(_:)), "g")
        next.tag = Int(NSFindPanelAction.next.rawValue)
        find.addItem(next)
        let previous = item("Find Previous", #selector(NSTextView.performFindPanelAction(_:)), "g", [.command, .shift])
        previous.tag = Int(NSFindPanelAction.previous.rawValue)
        find.addItem(previous)
        let useSelection = item("Use Selection for Find", #selector(NSTextView.performFindPanelAction(_:)), "e")
        useSelection.tag = Int(NSFindPanelAction.setFindString.rawValue)
        find.addItem(useSelection)
        let findMenuItem = item("Find", nil)
        findMenuItem.submenu = find
        menu.addItem(findMenuItem)
        menu.addItem(.separator())

        menu.addItem(item("Toggle Line Comment", #selector(EditorWindowController.toggleLineComment(_:)), "/"))
        menu.addItem(item("Toggle Block Comment", #selector(EditorWindowController.toggleBlockComment(_:)), "a", [.shift, .option]))
        menu.addItem(.separator())
        let lines = NSMenu(title: "Lines")
        lines.addItem(item("Move Line Up", #selector(EditorWindowController.moveLineUp(_:)), arrow(NSUpArrowFunctionKey), [.option]))
        lines.addItem(item("Move Line Down", #selector(EditorWindowController.moveLineDown(_:)), arrow(NSDownArrowFunctionKey), [.option]))
        lines.addItem(item("Copy Line Up", #selector(EditorWindowController.copyLineUp(_:)), arrow(NSUpArrowFunctionKey), [.option, .shift]))
        lines.addItem(item("Copy Line Down", #selector(EditorWindowController.copyLineDown(_:)), arrow(NSDownArrowFunctionKey), [.option, .shift]))
        lines.addItem(item("Delete Line", #selector(EditorWindowController.deleteLine(_:)), "k", [.command, .shift]))
        lines.addItem(.separator())
        lines.addItem(item("Insert Line Below", #selector(EditorWindowController.insertLineBelow(_:)), "\r"))
        lines.addItem(item("Insert Line Above", #selector(EditorWindowController.insertLineAbove(_:)), "\r", [.command, .shift]))
        lines.addItem(.separator())
        lines.addItem(item("Indent", #selector(EditorWindowController.indentLines(_:)), "]"))
        lines.addItem(item("Outdent", #selector(EditorWindowController.outdentLines(_:)), "["))
        let linesItem = item("Lines", nil)
        linesItem.submenu = lines
        menu.addItem(linesItem)
        let transform = NSMenu(title: "Transform")
        transform.addItem(item("Make Upper Case", #selector(EditorWindowController.upperCase(_:))))
        transform.addItem(item("Make Lower Case", #selector(EditorWindowController.lowerCase(_:))))
        let transformItem = item("Transform", nil)
        transformItem.submenu = transform
        menu.addItem(transformItem)
        return menu
    }

    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        menu.addItem(item("Command Palette…", #selector(EditorWindowController.commandPalette(_:)), "p", [.command, .shift]))
        menu.addItem(item("Go to Line…", #selector(EditorWindowController.goToLine(_:)), "g", [.control]))
        menu.addItem(item("Language Mode…", #selector(EditorWindowController.languageModeAction(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Right to Left", #selector(EditorWindowController.toggleDirectionAction(_:)), "r", [.command, .shift]))
        menu.addItem(item("Word Wrap", #selector(EditorWindowController.toggleWrapAction(_:)), "z", [.option]))
        menu.addItem(item("Syntax Highlighting for This File", #selector(EditorWindowController.toggleHighlightAction(_:))))
        menu.addItem(item("Syntax Highlighting", #selector(AppDelegate.toggleHighlightingGlobally(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Read Aloud", #selector(EditorWindowController.readAloudAction(_:)), "r", [.command, .option]))
        menu.addItem(item("Read Selection", #selector(EditorWindowController.readSelectionAction(_:)), "r", [.command, .option, .shift]))
        menu.addItem(item("Pause Reading", #selector(EditorWindowController.pauseReadingAction(_:)), "p", [.command, .option]))
        menu.addItem(item("Save as Audio…", #selector(EditorWindowController.saveAudioAction(_:))))
        menu.addItem(item("Dictate", #selector(EditorWindowController.dictateAction(_:)), "d", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Markdown Preview", #selector(EditorWindowController.toggleMarkdownPreviewAction(_:)), "v", [.command, .shift]))
        menu.addItem(item("Markdown Preview to the Side", #selector(EditorWindowController.toggleMarkdownSplitAction(_:)), "v", [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item("Zoom In", #selector(AppDelegate.zoomIn(_:)), "+"))
        let zoomInAlt = item("Zoom In", #selector(AppDelegate.zoomIn(_:)), "=")
        zoomInAlt.isHidden = true
        zoomInAlt.allowsKeyEquivalentWhenHidden = true
        menu.addItem(zoomInAlt)
        menu.addItem(item("Zoom Out", #selector(AppDelegate.zoomOut(_:)), "-"))
        menu.addItem(item("Reset Zoom", #selector(AppDelegate.resetZoom(_:)), "0"))
        menu.addItem(.separator())
        menu.addItem(item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        // ⌃Tab never reaches menus; KeyMonitor handles it. Shown here for discoverability.
        menu.addItem(item("Show Next Tab", #selector(EditorWindowController.nextTab(_:)), "\t", [.control]))
        menu.addItem(item("Show Previous Tab", #selector(EditorWindowController.previousTab(_:)), "\t", [.control, .shift]))
        for (title, action, key) in [("Show Next Tab", #selector(EditorWindowController.nextTab(_:)), "}"),
                                     ("Show Previous Tab", #selector(EditorWindowController.previousTab(_:)), "{")] {
            let other = item(title, action, key, [.command, .shift])
            other.isHidden = true
            other.allowsKeyEquivalentWhenHidden = true
            menu.addItem(other)
        }
        menu.addItem(.separator())
        menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        return menu
    }

    private static func helpMenu() -> NSMenu {
        let menu = NSMenu(title: "Help")
        menu.addItem(item("What’s New", #selector(AppDelegate.showWhatsNew(_:))))
        menu.addItem(item("EditIt on GitHub", #selector(AppDelegate.showProjectPage(_:))))
        return menu
    }
}

/// Fills File ▸ Open Recent when it opens, so recent files aren't read at launch.
final class RecentMenuDelegate: NSObject, NSMenuDelegate {
    static let shared = RecentMenuDelegate()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let paths = AppState.shared.recentPaths
        for path in paths.prefix(20) {
            let item = NSMenuItem(title: (path as NSString).abbreviatingWithTildeInPath,
                                  action: #selector(AppDelegate.openRecent(_:)), keyEquivalent: "")
            item.representedObject = path
            menu.addItem(item)
        }
        if !paths.isEmpty { menu.addItem(.separator()) }
        menu.addItem(NSMenuItem(title: "Clear Menu", action: paths.isEmpty ? nil : #selector(AppDelegate.clearRecent(_:)), keyEquivalent: ""))
    }
}
