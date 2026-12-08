import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controllers: [TerminalWindowController] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        ShellIntegration.install()
        NSApp.mainMenu = makeMainMenu()
        newWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { newWindow(nil) }
        return true
    }

    // MARK: Actions

    @objc func newWindow(_ sender: Any?) {
        let controller = TerminalWindowController()
        controller.onClose = { [weak self] c in
            self?.controllers.removeAll { $0 === c }
        }
        controllers.append(controller)
        if let previous = NSApp.keyWindow, previous.windowController is TerminalWindowController {
            let origin = previous.frame.origin
            controller.window?.setFrameOrigin(NSPoint(x: origin.x + 24, y: origin.y - 24))
        } else {
            controller.window?.center()
        }
        controller.showWindow(nil)
        controller.focusTerminal()
    }

    @objc func showSettings(_ sender: Any?) {
        SettingsWindowController.shared.showWindow(nil)
        SettingsWindowController.shared.window?.makeKeyAndOrderFront(nil)
    }

    @objc func biggerFont(_ sender: Any?) { Config.shared.fontSize = min(72, Config.shared.fontSize + 1) }
    @objc func smallerFont(_ sender: Any?) { Config.shared.fontSize = max(6, Config.shared.fontSize - 1) }
    @objc func resetFont(_ sender: Any?) { Config.shared.fontSize = Config.defaultFontSize }

    // MARK: Menu

    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let host = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            host.submenu = menu
            main.addItem(host)
            return menu
        }
        func item(_ title: String, _ action: Selector?, _ key: String = "",
                  _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = target
            return i
        }

        _ = submenu("VTX", [
            item("About VTX", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Settings…", #selector(showSettings(_:)), ",", target: self),
            .separator(),
            item("Hide VTX", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit VTX", #selector(NSApplication.terminate(_:)), "q"),
        ])
        _ = submenu("Shell", [
            item("New Window", #selector(newWindow(_:)), "n", target: self),
            .separator(),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w"),
        ])
        _ = submenu("Edit", [
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        _ = submenu("View", [
            item("Bigger", #selector(biggerFont(_:)), "+", target: self),
            item("Bigger", #selector(biggerFont(_:)), "=", target: self).hiddenAlternate(),
            item("Smaller", #selector(smallerFont(_:)), "-", target: self),
            item("Actual Size", #selector(resetFont(_:)), "0", target: self),
            .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        let window = submenu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
            .separator(),
            item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
        ])
        NSApp.windowsMenu = window
        return main
    }
}

private extension NSMenuItem {
    /// A second key equivalent for the same command (⌘= alongside ⌘+).
    func hiddenAlternate() -> NSMenuItem {
        isHidden = true
        allowsKeyEquivalentWhenHidden = true
        return self
    }
}
