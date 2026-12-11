import AppKit
import SwiftTerm

protocol TerminalPaneDelegate: AnyObject {
    func paneTitleDidChange(_ pane: TerminalPane)
    func paneProcessDidExit(_ pane: TerminalPane)
    /// The shell's `vmd` asked for a preview of the Markdown file at `path`
    /// beside this pane (`open`), or for it to go away (`!open`).
    func pane(_ pane: TerminalPane, wantsMarkdownPreview open: Bool, path: String)
}

/// One terminal session: its title bar (the running command), its terminal view and the shell
/// running in it. A window holds one or more panes, split side by side or
/// top and bottom.
///
/// The pane sits in the responder chain right after its terminal view, so
/// the Shell menu's commands (cd shortcuts, Clear, Command Menu…) land on
/// the focused pane without the window controller routing them.
final class TerminalPane: Pane, LocalProcessTerminalViewDelegate {
    let terminal = VTXTerminalView(frame: .zero)
    weak var delegate: TerminalPaneDelegate?

    /// The title the shell last set (OSC 0/2); empty if none.
    private var shellTitle = ""
    override var title: String { shellTitle }
    private(set) var processExited = false
    private var autosuggest: Autosuggest?
    private var markdownObservation: TerminalOscObservation?

    /// Only top/left/bottom/right are used.
    var padding = NSEdgeInsets(top: 48, left: 48, bottom: 48, right: 0) {
        didSet {
            if padding.top != oldValue.top || padding.left != oldValue.left
                || padding.bottom != oldValue.bottom || padding.right != oldValue.right {
                needsLayout = true
            }
        }
    }

    override func dimmedDidChange() {
        terminal.alphaValue = isDimmed ? 0.55 : 1
    }

    init(directory: String?) {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        addSubview(terminal)
        addSubview(bar)

        terminal.processDelegate = self
        terminal.menuProvider = { [weak self] in self?.makeContextMenu() }
        terminal.optionAsMetaKey = true
        terminal.changeScrollback(10_000)
        autosuggest = Autosuggest(terminal: terminal) { [weak self] in self?.localDirectory }
        autosuggest?.onCommandChange = { [weak self] command in self?.bar.setCommand(command) }
        let weakSelf = WeakRef(self)
        markdownObservation = MainActor.assumeIsolated {
            terminal.observeOscEvents(codes: [Autosuggest.oscCode]) { event in
                let payload = event.payload
                DispatchQueue.main.async { weakSelf.value?.handleShellReport(payload) }
            }
        }

        let dir = Self.usableDirectory(directory) ?? NSHomeDirectory()
        bar.setDirectory(dir, host: nil)
        let launch = ShellIntegration.launch(shell: Config.shared.shell)
        terminal.startProcess(
            executable: launch.executable,
            args: launch.args,
            environment: launch.environment,
            execName: launch.execName,
            currentDirectory: dir)
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func usableDirectory(_ path: String?) -> String? {
        var isDir: ObjCBool = false
        guard let path, FileManager.default.fileExists(atPath: path, isDirectory: &isDir),
              isDir.boolValue else { return nil }
        return path
    }

    override func focus() {
        window?.makeFirstResponder(terminal)
    }

    /// Ends the shell unless it has already exited.
    override func terminate() {
        markdownObservation?.cancel()
        markdownObservation = nil
        autosuggest?.invalidate()
        autosuggest = nil
        if !processExited { terminal.terminate() }
    }

    // MARK: Layout

    /// The title bar lives inside the top padding; it only pushes the
    /// terminal down when the padding is smaller than the bar.
    static func topInset(_ paddingY: CGFloat) -> CGFloat {
        max(paddingY, TitleBar.height)
    }

    override func layout() {
        super.layout()
        let b = bounds
        bar.frame = NSRect(x: 0, y: 0, width: b.width, height: TitleBar.height)
        let top = Self.topInset(padding.top)
        terminal.frame = NSRect(
            x: padding.left,
            y: top,
            width: max(0, b.width - padding.left - padding.right),
            height: max(0, b.height - top - padding.bottom))
    }

    // MARK: Appearance

    /// `split` is true when the window holds more than one pane; panes then
    /// keep a little room on the right so text doesn't touch the divider.
    override func apply(_ config: Config, split: Bool) {
        let bg = config.backgroundColor
        let fg = config.foregroundColor
        if terminal.font != config.font { terminal.font = config.font }
        terminal.nativeBackgroundColor = bg
        terminal.nativeForegroundColor = fg
        terminal.caretColor = config.cursorNSColor
        terminal.selectedTextBackgroundColor = config.selectionColor
        terminal.setCursorStyle(config.cursorStyle)
        terminal.installColors(config.ansiColors.map(\.terminalColor))
        fillColor = bg
        padding = NSEdgeInsets(top: config.paddingY, left: config.paddingX, bottom: config.paddingY,
                               right: split ? max(config.paddingRight, 12) : config.paddingRight)
        bar.setTextColor(fg)
        autosuggest?.enabled = config.autosuggest
        autosuggest?.font = config.font
        autosuggest?.color = fg.withAlphaComponent(0.4)
    }

    // MARK: Context menu

    /// User commands from `CommandMenu`, then the standard edit items.
    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = true
        menu.allowsContextMenuPlugIns = false   // no Services items
        if #available(macOS 15.2, *) { menu.automaticallyInsertsWritingToolsItems = false }
        let history = NSMenuItem(title: "History", action: nil, keyEquivalent: "")
        history.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
        history.submenu = NSMenu(title: "History")
        HistoryMenu.populate(history.submenu!, directory: localDirectory, target: self)
        menu.addItem(history)
        menu.addItem(.separator())
        if let entries = CommandMenu.load(), !entries.isEmpty {
            CommandMenu.add(entries, to: menu, target: self, action: #selector(runMenuCommand(_:)))
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        // Same as ⌘K: screen and scrollback; the key is shown as a reminder.
        let clear = menu.addItem(withTitle: "Clear Terminal", action: #selector(clearScrollback(_:)), keyEquivalent: "k")
        clear.target = self
        return menu
    }

    @objc func showCommandMenu(_ sender: Any?) {
        popUp(makeContextMenu())
    }

    @objc func showHistoryMenu(_ sender: Any?) {
        let menu = NSMenu(title: "History")
        HistoryMenu.populate(menu, directory: localDirectory, target: self)
        popUp(menu)
    }

    private func popUp(_ menu: NSMenu) {
        // At the mouse if it's over the terminal, else its top-left corner.
        let mouse = terminal.convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        let at = terminal.bounds.contains(mouse) ? mouse : NSPoint(x: 0, y: terminal.bounds.maxY)
        menu.popUp(positioning: nil, at: at, in: terminal)
    }

    @objc private func runMenuCommand(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? CommandMenu.Action else { return }
        switch action {
        case .run(let command): sendToShell(command + "\r")
        case .type(let command): sendToShell(command)
        case .background(let command):
            CommandMenu.runInBackground(command, directory: localDirectory)
        }
        focus()
    }

    /// Runs a command picked from the History menu, replacing the line.
    @objc func replayHistoryCommand(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? String else { return }
        replaceLine(with: command + "\r")
        focus()
    }

    /// Types a command from the History menu without running it.
    @objc func editHistoryCommand(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? String else { return }
        replaceLine(with: command)
        focus()
    }

    private func sendToShell(_ text: String) {
        terminal.send(data: ArraySlice(Array(text.utf8)))
    }

    // MARK: Shell shortcuts (Shell menu)

    /// Runs `command` at the prompt, replacing anything typed there. A
    /// leading space keeps it out of history with HIST_IGNORE_SPACE or
    /// HISTCONTROL=ignorespace. Refused while a full-screen program runs.
    private func runAtPrompt(_ command: String) {
        replaceLine(with: " " + command + "\r")
    }

    /// Clears what is typed at the prompt, then sends `text`. Refused while
    /// a full-screen program runs.
    private func replaceLine(with text: String) {
        guard !terminal.isAlternateScreen else {
            NSSound.beep()
            return
        }
        // ^E ^U: end of line, then kill the line (emacs keymap, the default).
        sendToShell("\u{05}\u{15}" + text)
    }

    @objc func goToParentDirectory(_ sender: Any?) { runAtPrompt("cd ..") }
    @objc func goToPreviousDirectory(_ sender: Any?) { runAtPrompt("cd - >/dev/null") }
    @objc func goToHomeDirectory(_ sender: Any?) { runAtPrompt("cd") }

    /// Like Terminal.app's ⌘K: drop the scrollback, and have the shell redraw
    /// its prompt at the top. In a full-screen program only the scrollback goes.
    @objc func clearScrollback(_ sender: Any?) {
        terminal.feed(text: "\u{1b}[3J")
        if !terminal.isAlternateScreen {
            sendToShell("\u{0c}")   // ^L
        }
    }

    /// The bar's directory when it is on this Mac (not host:/path).
    override var localDirectory: String? {
        bar.fullPath.hasPrefix("/") ? bar.fullPath : nil
    }

    @objc func revealDirectoryInFinder(_ sender: Any?) {
        guard let dir = localDirectory else { NSSound.beep(); return }
        NSWorkspace.shared.open(URL(fileURLWithPath: dir, isDirectory: true))
    }

    @objc func copyDirectoryPath(_ sender: Any?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(bar.fullPath, forType: .string)
    }

    // MARK: Markdown preview

    /// `vmd` (see `ShellIntegration`) sends `OSC 6973 ; md-open ; <path>`
    /// before starting the editor and `md-close` after it exits. The path is
    /// absolute and percent-encoded like the other reports. Ignored from a
    /// remote shell, whose files aren't on this Mac.
    private func handleShellReport(_ payload: [UInt8]) {
        let text = String(decoding: payload, as: UTF8.self)
        let parts = text.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts[0] == "md-open" || parts[0] == "md-close" else { return }
        let path = parts[1].removingPercentEncoding ?? parts[1]
        guard path.hasPrefix("/"), localDirectory != nil else { return }
        delegate?.pane(self, wantsMarkdownPreview: parts[0] == "md-open",
                       path: URL(fileURLWithPath: path).standardized.path)
    }

    // MARK: LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        shellTitle = title
        delegate?.paneTitleDidChange(self)
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory else { return }
        DispatchQueue.main.async { [weak self] in
            self?.updateDirectory(directory)
        }
    }

    private func updateDirectory(_ raw: String) {
        // OSC 7 payload is a file:// URL; tolerate a bare path too.
        if raw.hasPrefix("/") {
            bar.setDirectory(raw, host: nil)
            return
        }
        guard let url = URL(string: raw), url.scheme == "file" else { return }
        let path = url.path.isEmpty ? "/" : url.path
        let host = url.host ?? ""
        bar.setDirectory(path, host: Self.isLocal(host) ? nil : host)
    }

    private static let localHost: String = {
        var buf = [CChar](repeating: 0, count: 256)
        gethostname(&buf, buf.count)
        return String(cString: buf)
    }()

    private static func isLocal(_ host: String) -> Bool {
        if host.isEmpty || host == "localhost" { return true }
        func short(_ s: String) -> String {
            s.lowercased().split(separator: ".").first.map(String.init) ?? s.lowercased()
        }
        return short(host) == short(localHost)
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.processExited = true
            self.delegate?.paneProcessDidExit(self)
        }
    }
}

/// A split between panes (or nested splits) with a hairline divider in the
/// theme's colour.
final class PaneSplitView: NSSplitView {
    var lineColor: NSColor = .separatorColor {
        didSet { needsDisplay = true }
    }

    override var dividerColor: NSColor { lineColor }
    override var dividerThickness: CGFloat { 1 }

    /// Gives every child the same share of the space.
    func equalize() {
        let children = arrangedSubviews
        guard children.count > 1 else { return }
        let total = isVertical ? bounds.width : bounds.height
        let each = (total - dividerThickness * CGFloat(children.count - 1)) / CGFloat(children.count)
        for i in 0..<(children.count - 1) {
            setPosition(each * CGFloat(i + 1) + dividerThickness * CGFloat(i), ofDividerAt: i)
        }
    }
}
