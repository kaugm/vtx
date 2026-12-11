import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var controllers: [TerminalWindowController] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        ShellIntegration.install()
        CommandMenu.ensureFile()   // first launch: the example right-click menu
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

    /// The standard About panel, with a one-line description under the
    /// version. Name, icon, version and copyright come from Info.plist (see
    /// build-app.sh); only the description lives here, as the panel's credits.
    /// The build number is left out so the panel reads "Version 1.0.0" rather
    /// than repeating it in parentheses.
    @objc func showAbout(_ sender: Any?) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let credits = NSAttributedString(
            string: "Minimal macOS terminal emulator built for Cloud and AI engineers",
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph,
            ])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits, .version: ""])
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func biggerFont(_ sender: Any?) { Config.shared.fontSize = min(72, Config.shared.fontSize + 1) }
    @objc func smallerFont(_ sender: Any?) { Config.shared.fontSize = max(6, Config.shared.fontSize - 1) }
    @objc func resetFont(_ sender: Any?) { Config.shared.fontSize = Config.defaultFontSize }

    // MARK: Menu

    /// The History menu, rebuilt on open so it shows the latest commands.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let controller = NSApp.keyWindow?.windowController as? TerminalWindowController
        HistoryMenu.populate(menu, directory: controller?.activePane?.localDirectory, target: nil)
    }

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

        func arrow(_ key: Int) -> String { String(Character(UnicodeScalar(key)!)) }

        _ = submenu("vtx", [
            item("About vtx", #selector(showAbout(_:)), target: self),
            .separator(),
            item("Settings…", #selector(showSettings(_:)), ",", target: self),
            .separator(),
            item("Hide vtx", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit vtx", #selector(NSApplication.terminate(_:)), "q"),
        ])
        _ = submenu("Shell", [
            item("New Window", #selector(newWindow(_:)), "n", target: self),
            item("Split Left", #selector(TerminalWindowController.splitLeft(_:)), arrow(NSLeftArrowFunctionKey), [.command, .control]),
            item("Split Right", #selector(TerminalWindowController.splitRight(_:)), arrow(NSRightArrowFunctionKey), [.command, .control]),
            item("Split Up", #selector(TerminalWindowController.splitUp(_:)), arrow(NSUpArrowFunctionKey), [.command, .control]),
            item("Split Down", #selector(TerminalWindowController.splitDown(_:)), arrow(NSDownArrowFunctionKey), [.command, .control]),
            .separator(),
            item("Parent Directory", #selector(TerminalPane.goToParentDirectory(_:)), arrow(NSUpArrowFunctionKey)),
            item("Previous Directory", #selector(TerminalPane.goToPreviousDirectory(_:)), "["),
            item("Home Directory", #selector(TerminalPane.goToHomeDirectory(_:)), "h", [.command, .shift]),
            .separator(),
            item("Command Menu", #selector(TerminalPane.showCommandMenu(_:)), "p", [.command, .shift]),
            item("History Menu", #selector(TerminalPane.showHistoryMenu(_:)), "y"),
            item("Reveal Directory in Finder", #selector(TerminalPane.revealDirectoryInFinder(_:)), "f", [.command, .control]),
            item("Copy Directory Path", #selector(TerminalPane.copyDirectoryPath(_:)), "c", [.command, .control]),
            item("Clear Terminal", #selector(TerminalPane.clearScrollback(_:)), "k"),
            .separator(),
            item("Close Pane", #selector(TerminalWindowController.closePane(_:)), "w"),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift]),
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
        ])
        // Filled each time it opens, from the focused pane's history.
        let history = submenu("History", [])
        history.delegate = self
        let window = submenu("Window", [
            item("Zoom", #selector(NSWindow.performZoom(_:))),
            .separator(),
            item("Select Pane Left", #selector(TerminalWindowController.selectPaneLeft(_:)), arrow(NSLeftArrowFunctionKey), [.command, .option]),
            item("Select Pane Right", #selector(TerminalWindowController.selectPaneRight(_:)), arrow(NSRightArrowFunctionKey), [.command, .option]),
            item("Select Pane Above", #selector(TerminalWindowController.selectPaneUp(_:)), arrow(NSUpArrowFunctionKey), [.command, .option]),
            item("Select Pane Below", #selector(TerminalWindowController.selectPaneDown(_:)), arrow(NSDownArrowFunctionKey), [.command, .option]),
            .separator(),
            item("Move Divider Left", #selector(TerminalWindowController.moveDividerLeft(_:)), arrow(NSLeftArrowFunctionKey), [.control, .option]),
            item("Move Divider Right", #selector(TerminalWindowController.moveDividerRight(_:)), arrow(NSRightArrowFunctionKey), [.control, .option]),
            item("Move Divider Up", #selector(TerminalWindowController.moveDividerUp(_:)), arrow(NSUpArrowFunctionKey), [.control, .option]),
            item("Move Divider Down", #selector(TerminalWindowController.moveDividerDown(_:)), arrow(NSDownArrowFunctionKey), [.control, .option]),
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
