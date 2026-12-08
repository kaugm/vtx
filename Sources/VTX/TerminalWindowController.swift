import AppKit
import Combine
import SwiftTerm

/// Holds the directory bar and the terminal view, and applies padding.
/// Knows nothing about shells or settings; it only lays out.
final class TerminalContainerView: NSView {
    let bar = DirectoryBar()
    let terminal: LocalProcessTerminalView

    var padding = NSSize(width: 18, height: 16) {
        didSet { if padding != oldValue { needsLayout = true } }
    }

    var fillColor: NSColor = .black {
        didSet { layer?.backgroundColor = fillColor.cgColor }
    }

    init(terminal: LocalProcessTerminalView) {
        self.terminal = terminal
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        wantsLayer = true
        addSubview(terminal)
        addSubview(bar)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let b = bounds
        bar.frame = NSRect(x: 0, y: 0, width: b.width, height: DirectoryBar.height)
        let top = DirectoryBar.height + padding.height
        terminal.frame = NSRect(
            x: padding.width,
            y: top,
            width: max(0, b.width - padding.width * 2),
            height: max(0, b.height - top - padding.height))
    }
}

final class TerminalWindowController: NSWindowController, NSWindowDelegate, LocalProcessTerminalViewDelegate {
    private let container: TerminalContainerView
    private var terminal: LocalProcessTerminalView { container.terminal }
    private var configObserver: AnyCancellable?
    private var processExited = false
    var onClose: ((TerminalWindowController) -> Void)?

    private static let localHost: String = {
        var buf = [CChar](repeating: 0, count: 256)
        gethostname(&buf, buf.count)
        return String(cString: buf)
    }()

    init() {
        let config = Config.shared
        let term = LocalProcessTerminalView(frame: .zero)
        container = TerminalContainerView(terminal: term)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "VTX"
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = true
        }
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.tabbingMode = .disallowed
        window.contentView = container
        window.isRestorable = false

        super.init(window: window)
        window.delegate = self

        term.processDelegate = self
        term.optionAsMetaKey = true
        term.changeScrollback(10_000)
        term.installColors(Config.ansiPalette.map { NSColor(hex: $0)!.terminalColor })
        apply(config)
        window.setContentSize(Self.contentSize(for: config, cols: 100, rows: 30))
        window.contentMinSize = Self.contentSize(for: config, cols: 20, rows: 4)

        configObserver = config.objectWillChange
            .receive(on: RunLoop.main)   // fires after the new value is stored
            .sink { [weak self] in self?.apply(Config.shared) }

        container.bar.setDirectory(NSHomeDirectory(), host: nil)
        startShell()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func startShell() {
        let launch = ShellIntegration.launch(shell: Config.shared.shell)
        terminal.startProcess(
            executable: launch.executable,
            args: launch.args,
            environment: launch.environment,
            execName: launch.execName,
            currentDirectory: NSHomeDirectory())
    }

    func focusTerminal() {
        window?.makeFirstResponder(terminal)
    }

    // MARK: Appearance

    private func apply(_ config: Config) {
        let bg = config.backgroundColor
        let fg = config.foregroundColor
        if terminal.font != config.font { terminal.font = config.font }
        terminal.nativeBackgroundColor = bg
        terminal.nativeForegroundColor = fg
        terminal.caretColor = config.cursorNSColor
        terminal.selectedTextBackgroundColor = config.selectionColor
        terminal.setCursorStyle(config.cursorStyle)
        container.fillColor = bg
        container.padding = NSSize(width: config.paddingX, height: config.paddingY)
        container.bar.setTextColor(fg)
        window?.backgroundColor = bg
        window?.appearance = NSAppearance(named: bg.isDark ? .darkAqua : .aqua)
    }

    /// Window content size that fits `cols` x `rows` cells with current padding.
    private static func contentSize(for config: Config, cols: Int, rows: Int) -> NSSize {
        let font = config.font
        let cellW = ("W" as NSString).size(withAttributes: [.font: font]).width
        let cellH = ceil(font.ascender - font.descender + font.leading)
        let top = DirectoryBar.height + config.paddingY
        return NSSize(width: ceil(cellW * CGFloat(cols) + config.paddingX * 2),
                      height: ceil(cellH * CGFloat(rows) + top + config.paddingY))
    }

    // MARK: LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        // The title bar is hidden; keep the title for Mission Control / Window menu.
        window?.title = title.isEmpty ? "VTX" : title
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
            container.bar.setDirectory(raw, host: nil)
            return
        }
        guard let url = URL(string: raw), url.scheme == "file" else { return }
        let path = url.path.isEmpty ? "/" : url.path
        let host = url.host ?? ""
        container.bar.setDirectory(path, host: Self.isLocal(host) ? nil : host)
    }

    private static func isLocal(_ host: String) -> Bool {
        if host.isEmpty || host == "localhost" { return true }
        func short(_ s: String) -> String {
            s.lowercased().split(separator: ".").first.map(String.init) ?? s.lowercased()
        }
        return short(host) == short(localHost)
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        DispatchQueue.main.async { [weak self] in
            self?.processExited = true
            self?.window?.close()
        }
    }

    // MARK: Window

    func windowWillClose(_ notification: Notification) {
        configObserver = nil
        if !processExited {
            terminal.terminate()
        }
        onClose?(self)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        focusTerminal()
    }
}

private extension NSColor {
    var isDark: Bool {
        let c = usingColorSpace(.sRGB) ?? self
        let lum = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
        return lum < 0.5
    }
}
