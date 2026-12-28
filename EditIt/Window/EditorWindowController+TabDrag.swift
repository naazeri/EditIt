import AppKit

/// A tab dragged off its strip, as in a browser: it becomes a window that follows the pointer, and
/// joins another window when it's dropped on that one's tabs.
extension EditorWindowController {
    func tearOffTab(at index: Int, holdingTabAt grip: CGFloat) {
        guard documents.indices.contains(index), let window, window.attachedSheet == nil else { return }
        let moving: EditorWindowController
        if documents.count == 1 {
            // The only tab is the window.
            guard !window.styleMask.contains(.fullScreen) else { return }
            moving = self
        } else {
            let size = window.styleMask.contains(.fullScreen) || window.isZoomed ? NSSize(width: 900, height: 640) : window.frame.size
            let document = giveAway(at: index)
            moving = AppDelegate.shared.newWindow(frame: NSRect(origin: window.frame.origin, size: size))
            moving.adopt(document, at: 0)
        }
        moving.followPointer(holdingTabAt: grip)
        AppDelegate.shared.windows.forEach { $0.tabBar.pointerSettled() }
    }

    /// Moves the window with the pointer until the button is released.
    private func followPointer(holdingTabAt grip: CGFloat) {
        guard let window else { return }
        // Where the pointer holds the window: its first tab, at the same spot as before.
        let hold = NSPoint(x: tabBar.leadingInset + min(grip, 210), y: window.frame.height - TabBarView.height / 2)
        var target: (window: EditorWindowController, index: Int)?

        func moved(to point: NSPoint) {
            window.setFrameOrigin(NSPoint(x: point.x - hold.x, y: point.y - hold.y))
            let found = dropTarget(at: point)
            if let old = target?.window, old !== found?.window { old.tabBar.showDrop(at: nil) }
            found?.window.tabBar.showDrop(at: found?.index)
            window.alphaValue = found == nil ? 1 : 0.55
            target = found
        }

        moved(to: Self.pointer(NSApp.currentEvent))
        while let event = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture,
                                          inMode: .eventTracking, dequeue: true) {
            moved(to: Self.pointer(event))
            if event.type == .leftMouseUp { break }
        }
        window.alphaValue = 1
        if let target {
            target.window.tabBar.showDrop(at: nil)
            target.window.adopt(giveAway(at: 0), at: target.index)
            target.window.window?.makeKeyAndOrderFront(nil)
            closeEmptied()
        } else {
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// The other window whose tabs are under the pointer, unless something covers them.
    private func dropTarget(at point: NSPoint) -> (window: EditorWindowController, index: Int)? {
        let under = NSApp.orderedWindows.first { $0 !== window && $0.isVisible && !$0.isMiniaturized && $0.frame.contains(point) }
        guard let under, under.attachedSheet == nil, let other = under.windowController as? EditorWindowController,
              let index = other.tabBar.dropIndex(at: under.convertPoint(fromScreen: point)) else { return nil }
        return (other, index)
    }

    /// Where the pointer was at an event. The event's own window may have moved since.
    private static func pointer(_ event: NSEvent?) -> NSPoint {
        guard let location = event?.cgEvent?.location, let main = NSScreen.screens.first else { return NSEvent.mouseLocation }
        return NSPoint(x: location.x, y: main.frame.maxY - location.y)
    }
}
