import AppKit

/// The single strip above the terminal. It occupies the (invisible) title bar
/// area, shows the shell's working directory, and acts like a title bar:
/// drag to move, double-click to zoom. Long paths truncate in the middle;
/// the full path is in the tooltip and the right-click menu.
final class DirectoryBar: NSView {
    static let height: CGFloat = 26

    private let label = NSTextField(labelWithString: "")
    private(set) var fullPath: String = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.lineBreakMode = .byTruncatingMiddle
        label.alignment = .center
        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
        ])
        menu = makeMenu()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Keep the label from swallowing clicks so the bar drags the window.
        frame.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            window?.zoom(nil)
        } else {
            window?.performDrag(with: event)
        }
    }

    func setTextColor(_ color: NSColor) {
        label.textColor = color.withAlphaComponent(0.55)
    }

    /// `host` is non-nil when the directory belongs to another machine
    /// (e.g. a remote shell over ssh that emits OSC 7).
    func setDirectory(_ path: String, host: String?) {
        fullPath = host.map { "\($0):\(path)" } ?? path
        label.stringValue = host.map { "\($0):\(DirectoryBar.abbreviate(path, home: nil))" }
            ?? DirectoryBar.abbreviate(path, home: NSHomeDirectory())
        toolTip = fullPath
    }

    static func abbreviate(_ path: String, home: String?) -> String {
        guard let home, !home.isEmpty else { return path }
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    private func makeMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: "Copy Path", action: #selector(copyPath), keyEquivalent: "").target = self
        m.addItem(withTitle: "Reveal in Finder", action: #selector(reveal), keyEquivalent: "").target = self
        return m
    }

    @objc private func copyPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fullPath, forType: .string)
    }

    @objc private func reveal() {
        guard FileManager.default.fileExists(atPath: fullPath) else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: fullPath)
    }
}
