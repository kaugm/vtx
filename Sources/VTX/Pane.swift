import AppKit

/// What every leaf of a window's split tree is: a title bar strip on top and
/// some content below. `TerminalPane` runs a shell; `MarkdownPane` previews a
/// Markdown file. The window controller splits, focuses, dims, resizes and
/// closes panes without caring which kind they are.
class Pane: NSView {
    let bar = TitleBar()

    /// Shown as the window title while the pane has focus; empty for "vtx".
    var title: String { "" }

    /// Fades the panes that don't have focus, so the one that does stands
    /// out when the window is split.
    var isDimmed = false {
        didSet { if isDimmed != oldValue { dimmedDidChange() } }
    }

    var fillColor: NSColor = .black {
        didSet { layer?.backgroundColor = fillColor.cgColor }
    }

    /// A directory on this Mac that belongs to the pane: where a shell split
    /// from it starts. Nil when there is none (e.g. a remote shell).
    var localDirectory: String? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Gives the pane's content keyboard focus.
    func focus() {}

    /// Releases what the pane holds (a shell, a file watch). Called once,
    /// when the pane leaves the window.
    func terminate() {}

    /// `split` is true when the window holds more than one pane.
    func apply(_ config: Config, split: Bool) {}

    func dimmedDidChange() {}
}
