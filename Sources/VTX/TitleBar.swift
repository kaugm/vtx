import AppKit

/// The single strip above the terminal. It occupies the (invisible) title bar
/// area and acts like one: drag to move, double-click to zoom. It shows the
/// command running in the pane, or "vtx" at the prompt; the prompt already
/// shows the directory. The directory is still in the tooltip and the
/// right-click menu (copy it, reveal it in Finder).
///
/// The running command comes from the zsh integration; in other shells the
/// bar always reads "vtx".
final class TitleBar: NSView {
    static let height: CGFloat = 26
    static let idleText = "vtx"

    private let label = NSTextField(labelWithString: TitleBar.idleText)
    /// The shell's working directory, or `host:/path` for a remote one.
    private(set) var fullPath: String = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.lineBreakMode = .byTruncatingTail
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

    /// The command line now running, or nil when the shell is at its prompt.
    /// Only the first line of a multi-line command is shown.
    func setCommand(_ command: String?) {
        let trimmed = command?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            label.stringValue = Self.idleText
            return
        }
        let lines = trimmed.split(separator: "\n", omittingEmptySubsequences: true)
        let first = String(lines.first ?? "")
        label.stringValue = lines.count > 1 ? first + " …" : first
    }

    /// `host` is non-nil when the directory belongs to another machine
    /// (e.g. a remote shell over ssh that emits OSC 7).
    func setDirectory(_ path: String, host: String?) {
        fullPath = host.map { "\($0):\(path)" } ?? path
        toolTip = fullPath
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
