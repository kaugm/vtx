import AppKit
import Combine
import SwiftTerm

/// The window's content: holds the single root of the pane tree, either one
/// `TerminalPane` or a `PaneSplitView` of panes and further splits.
private final class PaneHostView: NSView {
    var fillColor: NSColor = .black {
        didSet { layer?.backgroundColor = fillColor.cgColor }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    var root: NSView? { subviews.first }

    func setRoot(_ view: NSView) {
        subviews.forEach { $0.removeFromSuperview() }
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
    }
}

/// One window: a tree of terminal panes split side by side or top and
/// bottom. ⌃⌘ and an arrow splits the focused pane, the new one appearing on
/// that side; ⌥⌘ and an arrow moves focus that way; ⌃⌥ and an arrow moves a
/// divider of the focused pane. ⌘W closes the focused pane and the window
/// with its last one.
final class TerminalWindowController: NSWindowController, NSWindowDelegate, NSSplitViewDelegate, NSMenuItemValidation, TerminalPaneDelegate {
    private let host = PaneHostView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
    private var configObserver: AnyCancellable?
    private var appearanceObserver: AnyCancellable?
    private var responderObserver: AnyCancellable?
    private var keyMonitor: Any?
    /// The pane that last had focus; keeps menu commands working while
    /// focus is briefly elsewhere (a popup menu, the title bar).
    private weak var lastActivePane: Pane?
    var onClose: ((TerminalWindowController) -> Void)?

    /// A pane is never squeezed below this many points either way.
    private static let minPaneLength: CGFloat = 120

    init() {
        let config = Config.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "vtx"
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = true
        }
        window.collectionBehavior.insert(.fullScreenNone)
        window.tabbingMode = .disallowed
        window.contentView = host
        window.isRestorable = false

        super.init(window: window)
        window.delegate = self

        let pane = makePane(directory: nil)
        host.setRoot(pane)
        lastActivePane = pane
        apply(config)
        window.setContentSize(Self.contentSize(for: config, cols: 100, rows: 30))
        window.contentMinSize = Self.contentSize(for: config, cols: 20, rows: 4)

        configObserver = config.objectWillChange
            .receive(on: RunLoop.main)   // fires after the new value is stored
            .sink { [weak self] in self?.apply(Config.shared) }
        // Terminal.app's Basic profile follows light/dark mode; so do we.
        appearanceObserver = NSApp.publisher(for: \.effectiveAppearance)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.apply(Config.shared) }
        responderObserver = window.publisher(for: \.firstResponder)
            .sink { [weak self] responder in self?.firstResponderChanged(responder) }
        // ⌃⌥ and an arrow has no ⌘, so the terminal would take it for its
        // program before the menu sees it: catch it first.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]) == [.control, .option],
                  let direction = Self.arrowDirection(event.keyCode)
            else { return event }
            self.moveDivider(direction)
            return nil
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Panes

    /// Every pane in the window, left to right and top to bottom.
    private var panes: [Pane] {
        func leaves(_ view: NSView) -> [Pane] {
            if let pane = view as? Pane { return [pane] }
            if let split = view as? NSSplitView { return split.arrangedSubviews.flatMap(leaves) }
            return []
        }
        return host.root.map(leaves) ?? []
    }

    /// The pane holding keyboard focus, else the one that last had it.
    var activePane: Pane? {
        var view = window?.firstResponder as? NSView
        while let v = view {
            if let pane = v as? Pane { return pane }
            view = v.superview
        }
        if let last = lastActivePane, last.window === window { return last }
        return panes.first
    }

    private func makePane(directory: String?) -> TerminalPane {
        let pane = TerminalPane(directory: directory)
        pane.delegate = self
        return pane
    }

    func focusTerminal() {
        activePane?.focus()
    }

    private func firstResponderChanged(_ responder: NSResponder?) {
        var view = responder as? NSView
        while let v = view {
            if let pane = v as? Pane {
                lastActivePane = pane
                break
            }
            view = v.superview
        }
        refreshFocusState()
    }

    /// Dims the panes without focus and shows the focused pane's title.
    private func refreshFocusState() {
        let all = panes
        let active = activePane
        for pane in all {
            pane.isDimmed = all.count > 1 && pane !== active
        }
        let title = active?.title ?? ""
        window?.title = title.isEmpty ? "vtx" : title
    }

    // MARK: Splitting

    // The new pane appears on the side named.
    @objc func splitLeft(_ sender: Any?) { split(vertical: true, before: true) }
    @objc func splitRight(_ sender: Any?) { split(vertical: true, before: false) }
    @objc func splitUp(_ sender: Any?) { split(vertical: false, before: true) }
    @objc func splitDown(_ sender: Any?) { split(vertical: false, before: false) }

    /// `vertical`: side by side (else top and bottom). `before`: the new pane
    /// goes left of or above the current one (else right of or below).
    private func split(vertical: Bool, before: Bool) {
        guard let current = activePane else { return }
        let length = vertical ? current.bounds.width : current.bounds.height
        guard length >= Self.minPaneLength * 2 + 1 else {
            NSSound.beep()   // too small to hold two panes
            return
        }
        // The new shell starts where the current one is, when that's local.
        let pane = makePane(directory: current.localDirectory)
        insert(pane, beside: current, vertical: vertical, before: before, nest: false)
        apply(Config.shared)
        pane.focus()
    }

    /// Puts `pane` on one side of `current`. With `nest`, the two always
    /// share `current`'s space half and half; otherwise a split running the
    /// same way as the one `current` is in takes the new pane as one more
    /// equal share.
    private func insert(_ pane: Pane, beside current: Pane, vertical: Bool, before: Bool, nest: Bool) {
        if !nest, let parent = current.superview as? PaneSplitView, parent.isVertical == vertical {
            let index = parent.arrangedSubviews.firstIndex(of: current) ?? parent.arrangedSubviews.count - 1
            parent.insertArrangedSubview(pane, at: before ? index : index + 1)
            parent.adjustSubviews()
            parent.equalize()
        } else {
            let split = makeSplit(vertical: vertical)
            replace(current, with: split)
            for view in before ? [pane, current] : [current, pane] {
                split.addArrangedSubview(view)
            }
            split.adjustSubviews()
            split.equalize()
        }
    }

    private func makeSplit(vertical: Bool) -> PaneSplitView {
        let split = PaneSplitView(frame: .zero)
        split.isVertical = vertical
        split.dividerStyle = .thin
        split.delegate = self
        split.lineColor = Config.shared.foregroundColor.withAlphaComponent(0.18)
        return split
    }

    /// Puts `new` where `old` is in the tree, with the same frame.
    private func replace(_ old: NSView, with new: NSView) {
        if let split = old.superview as? NSSplitView {
            let index = split.arrangedSubviews.firstIndex(of: old) ?? 0
            new.frame = old.frame
            old.removeFromSuperview()
            split.insertArrangedSubview(new, at: index)
        } else {
            old.removeFromSuperview()
            host.setRoot(new)
        }
    }

    // MARK: Closing

    /// ⌘W: closes the focused pane, or the window when it is the last one.
    @objc func closePane(_ sender: Any?) {
        guard let pane = activePane else { return }
        if panes.count <= 1 {
            window?.performClose(sender)
        } else {
            remove(pane)
        }
    }

    private func remove(_ pane: Pane) {
        // A shell's Markdown previews go with it.
        for preview in previews(of: pane) { remove(preview) }
        guard let split = pane.superview as? NSSplitView else {
            // The only pane: the window goes with it.
            window?.close()
            return
        }
        let wasActive = pane === activePane
        let siblings = split.arrangedSubviews
        let index = siblings.firstIndex(of: pane) ?? 0
        let neighbor = index > 0 ? siblings[index - 1] : siblings[min(1, siblings.count - 1)]

        pane.terminate()
        pane.removeFromSuperview()

        if split.arrangedSubviews.count == 1, let only = split.arrangedSubviews.first {
            only.removeFromSuperview()
            if let inner = only as? NSSplitView, let outer = split.superview as? NSSplitView,
               inner.isVertical == outer.isVertical {
                // Same direction as the split around it: merge into that one
                // rather than nesting.
                let at = outer.arrangedSubviews.firstIndex(of: split) ?? 0
                let children = inner.arrangedSubviews
                split.removeFromSuperview()
                for (offset, child) in children.enumerated() {
                    child.removeFromSuperview()
                    outer.insertArrangedSubview(child, at: at + offset)
                }
                outer.adjustSubviews()
            } else {
                replace(split, with: only)
            }
        } else {
            split.adjustSubviews()
        }

        apply(Config.shared)
        if wasActive || window?.firstResponder == nil || window?.firstResponder === window {
            Self.firstPane(in: neighbor)?.focus()
        }
        refreshFocusState()
    }

    private static func firstPane(in view: NSView) -> Pane? {
        if let pane = view as? Pane { return pane }
        if let split = view as? NSSplitView { return split.arrangedSubviews.lazy.compactMap(firstPane).first }
        return nil
    }

    // MARK: Moving between panes

    @objc func selectPaneLeft(_ sender: Any?) { selectPane(.left) }
    @objc func selectPaneRight(_ sender: Any?) { selectPane(.right) }
    @objc func selectPaneUp(_ sender: Any?) { selectPane(.up) }
    @objc func selectPaneDown(_ sender: Any?) { selectPane(.down) }

    private enum Direction { case left, right, up, down }

    /// Focuses the nearest pane in `direction`, preferring one that lines up
    /// with the current pane.
    private func selectPane(_ direction: Direction) {
        guard let current = activePane else { return }
        // Window coordinates: y grows upward.
        let from = current.convert(current.bounds, to: nil)
        var best: (pane: Pane, score: CGFloat)?
        for pane in panes where pane !== current {
            let to = pane.convert(pane.bounds, to: nil)
            let gap: CGFloat
            let offset: CGFloat
            switch direction {
            case .left:  gap = from.minX - to.maxX; offset = abs(to.midY - from.midY)
            case .right: gap = to.minX - from.maxX; offset = abs(to.midY - from.midY)
            case .up:    gap = to.minY - from.maxY; offset = abs(to.midX - from.midX)
            case .down:  gap = from.minY - to.maxY; offset = abs(to.midX - from.midX)
            }
            guard gap >= -2 else { continue }   // not in that direction
            let score = gap * 4 + offset
            if best == nil || score < best!.score { best = (pane, score) }
        }
        if let target = best?.pane {
            target.focus()
        } else {
            NSSound.beep()
        }
    }

    // MARK: Moving dividers

    private static func arrowDirection(_ keyCode: UInt16) -> Direction? {
        switch keyCode {
        case 123: return .left
        case 124: return .right
        case 125: return .down
        case 126: return .up
        default: return nil
        }
    }

    @objc func moveDividerLeft(_ sender: Any?) { moveDivider(.left) }
    @objc func moveDividerRight(_ sender: Any?) { moveDivider(.right) }
    @objc func moveDividerUp(_ sender: Any?) { moveDivider(.up) }
    @objc func moveDividerDown(_ sender: Any?) { moveDivider(.down) }

    /// Moves one of the focused pane's dividers two cells in `direction`: the
    /// divider on that side of the pane, or, when the pane has none there (it
    /// touches the window edge), the one on the other side. Does nothing when
    /// no divider runs that way or it can't move further.
    private func moveDivider(_ direction: Direction) {
        guard let current = activePane else { return }
        let vertical = direction == .left || direction == .right
        // Left/up is towards lower indexes: split views lay out their children
        // left to right and top to bottom.
        let towardsStart = direction == .left || direction == .up

        // The nearest divider on each side of the pane, walking up the tree.
        var before: (split: PaneSplitView, index: Int)?
        var after: (split: PaneSplitView, index: Int)?
        var child: NSView = current
        while let split = child.superview as? PaneSplitView, before == nil || after == nil {
            if split.isVertical == vertical, let i = split.arrangedSubviews.firstIndex(of: child) {
                if before == nil, i > 0 { before = (split, i - 1) }
                if after == nil, i < split.arrangedSubviews.count - 1 { after = (split, i) }
            }
            child = split
        }
        guard let (split, index) = towardsStart ? (before ?? after) : (after ?? before) else { return }

        let cell = Self.cellSize(for: Config.shared)
        let step = 2 * (vertical ? cell.width : cell.height)
        let views = split.arrangedSubviews
        let first = views[index].frame, second = views[index + 1].frame
        let position = vertical ? first.maxX : first.maxY
        let lowest = (vertical ? first.minX : first.minY) + Self.minPaneLength
        let highest = (vertical ? second.maxX : second.maxY) - Self.minPaneLength
        // Split views are flipped, so up is towards a smaller y, like left.
        let target = towardsStart ? max(position - step, lowest) : min(position + step, highest)
        guard towardsStart ? target < position - 0.5 : target > position + 0.5 else { return }
        split.setPosition(target, ofDividerAt: index)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(selectPaneLeft(_:)), #selector(selectPaneRight(_:)),
             #selector(selectPaneUp(_:)), #selector(selectPaneDown(_:)),
             #selector(moveDividerLeft(_:)), #selector(moveDividerRight(_:)),
             #selector(moveDividerUp(_:)), #selector(moveDividerDown(_:)):
            return panes.count > 1
        default:
            return true
        }
    }

    // MARK: NSSplitViewDelegate

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        let before = splitView.arrangedSubviews[index].frame
        return max(proposed, (splitView.isVertical ? before.minX : before.minY) + Self.minPaneLength)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        let after = splitView.arrangedSubviews[index + 1].frame
        return min(proposed, (splitView.isVertical ? after.maxX : after.maxY) - Self.minPaneLength)
    }

    // MARK: TerminalPaneDelegate

    func paneTitleDidChange(_ pane: TerminalPane) {
        // The title bar is hidden; keep the title for Mission Control / Window menu.
        if pane === activePane { refreshFocusState() }
    }

    func paneProcessDidExit(_ pane: TerminalPane) {
        guard pane.window === window else { return }
        remove(pane)
    }

    // MARK: Markdown preview

    private func previews(of pane: Pane) -> [MarkdownPane] {
        guard let owner = pane as? TerminalPane else { return [] }
        return panes.compactMap { $0 as? MarkdownPane }.filter { $0.owner === owner }
    }

    /// `vmd` in `pane`: the preview takes the right half of the pane's
    /// space while the editor runs, and goes when it exits. Focus stays on
    /// the editor.
    func pane(_ pane: TerminalPane, wantsMarkdownPreview open: Bool, path: String) {
        guard pane.window === window else { return }
        let existing = previews(of: pane)
        guard open else {
            for preview in existing where preview.path == path { remove(preview) }
            return
        }
        if existing.contains(where: { $0.path == path }) { return }
        for preview in existing { remove(preview) }
        guard pane.bounds.width >= Self.minPaneLength * 2 + 1 else {
            NSSound.beep()   // too narrow to hold both
            return
        }
        let wasActive = pane === activePane
        let preview = MarkdownPane(path: path, owner: pane)
        insert(preview, beside: pane, vertical: true, before: false, nest: true)
        apply(Config.shared)
        if wasActive { pane.focus() }
        refreshFocusState()
    }

    // MARK: Appearance

    private func apply(_ config: Config) {
        let bg = config.backgroundColor
        let all = panes
        for pane in all {
            pane.apply(config, split: all.count > 1)
        }
        func colorSplits(_ view: NSView) {
            guard let split = view as? PaneSplitView else { return }
            split.lineColor = config.foregroundColor.withAlphaComponent(0.18)
            split.arrangedSubviews.forEach(colorSplits)
        }
        host.root.map(colorSplits)
        host.fillColor = bg
        window?.backgroundColor = bg
        window?.appearance = NSAppearance(named: bg.isDark ? .darkAqua : .aqua)
        refreshFocusState()
    }

    /// Window content size that fits `cols` x `rows` cells with current padding.
    private static func contentSize(for config: Config, cols: Int, rows: Int) -> NSSize {
        let cell = cellSize(for: config)
        let top = TerminalPane.topInset(config.paddingY)
        return NSSize(width: ceil(cell.width * CGFloat(cols) + config.paddingX + config.paddingRight),
                      height: ceil(cell.height * CGFloat(rows) + top + config.paddingY))
    }

    /// The size of one character cell in the configured font.
    private static func cellSize(for config: Config) -> NSSize {
        let font = config.font
        return NSSize(width: ("W" as NSString).size(withAttributes: [.font: font]).width,
                      height: ceil(font.ascender - font.descender + font.leading))
    }

    // MARK: Window

    func windowWillClose(_ notification: Notification) {
        configObserver = nil
        appearanceObserver = nil
        responderObserver = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        for pane in panes {
            (pane as? TerminalPane)?.delegate = nil
            pane.terminate()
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
