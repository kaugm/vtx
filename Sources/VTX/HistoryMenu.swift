import AppKit

/// Recent commands to run again, shown in the History menu in the menu bar,
/// as a submenu of the right-click menu, and with ⌘Y at the mouse.
///
/// Clicking a command replaces whatever is typed at the prompt and runs it;
/// holding Option turns each item into "type it, don't run it" so it can be
/// edited first.
enum HistoryMenu {
    static let limit = 25
    private static let maxTitleLength = 70

    /// Replaces the items of `menu`. Items send their actions to `target`, or
    /// along the responder chain (the focused pane) when it is nil.
    static func populate(_ menu: NSMenu, directory: String?, target: AnyObject?) {
        menu.removeAllItems()
        let history = CommandHistory.shared
        let recent = history.recent(limit: limit)
        if recent.isEmpty {
            let none = NSMenuItem(title: "No History", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
            return
        }
        add(recent, to: menu, target: target)

        if let directory {
            let here = history.recent(limit: limit, directory: directory)
            if !here.isEmpty {
                menu.addItem(.separator())
                let name = (directory as NSString).abbreviatingWithTildeInPath
                let item = NSMenuItem(title: "In \(name)", action: nil, keyEquivalent: "")
                item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
                let sub = NSMenu(title: item.title)
                add(here, to: sub, target: target)
                item.submenu = sub
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let hint = NSMenuItem(title: "Hold ⌥ to edit before running", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
    }

    /// Each command twice: a run item, and an Option alternate that types it.
    private static func add(_ commands: [String], to menu: NSMenu, target: AnyObject?) {
        for command in commands {
            let title = shortTitle(command)
            let run = NSMenuItem(title: title, action: #selector(TerminalPane.replayHistoryCommand(_:)), keyEquivalent: "")
            run.target = target
            run.representedObject = command
            run.toolTip = command
            menu.addItem(run)

            let edit = NSMenuItem(title: title, action: #selector(TerminalPane.editHistoryCommand(_:)), keyEquivalent: "")
            edit.target = target
            edit.representedObject = command
            edit.toolTip = command
            edit.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: "Edit")
            edit.keyEquivalentModifierMask = .option
            edit.isAlternate = true
            menu.addItem(edit)
        }
    }

    private static func shortTitle(_ command: String) -> String {
        command.count <= maxTitleLength ? command : command.prefix(maxTitleLength - 1) + "…"
    }
}
