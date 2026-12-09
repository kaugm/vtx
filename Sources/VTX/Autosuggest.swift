import AppKit
import SwiftTerm

/// Fish-style suggestions: after the text at the prompt, vtx shows the rest
/// of a command from `CommandHistory` in dim text. → (or End, or ⌃F) types
/// it; ⌥→ types its next word. Any other key goes to the shell as usual.
///
/// vtx can't see the shell's edit line on its own; the zsh integration
/// reports it with OSC 6973 (see `ShellIntegration`). Without those reports,
/// as in bash and fish, nothing is shown. Nothing is shown either while the
/// cursor isn't at the end of the line, in vi command mode, or when another
/// plugin such as zsh-autosuggestions already shows a suggestion.
final class Autosuggest {
    static let oscCode = 6973

    private weak var terminal: VTXTerminalView?
    private let directory: () -> String?
    private let ghost = GhostTextView()
    private var observation: TerminalOscObservation?
    private var keyMonitor: Any?
    private weak var caret: NSView?

    /// The command waiting for its exit status, and where it started.
    private var running: (command: String, directory: String?)?
    /// The text still to type: the suggestion minus what's at the prompt.
    private var remainder = ""
    /// Where the ghost goes after typing ahead of the shell's echo (see
    /// `keyDown`), until the caret catches up.
    private var ahead: NSPoint?

    /// Called with the command line when one starts running, and with nil
    /// when the shell is back at its prompt.
    var onCommandChange: ((String?) -> Void)?

    var enabled = true {
        didSet { if !enabled { hide() } }
    }
    var font: NSFont = .monospacedSystemFont(ofSize: 11, weight: .regular) {
        didSet { ghost.font = font; reposition() }
    }
    var color: NSColor = .gray {
        didSet { ghost.color = color }
    }

    init(terminal: VTXTerminalView, directory: @escaping () -> String?) {
        self.terminal = terminal
        self.directory = directory
        ghost.isHidden = true
        terminal.addSubview(ghost)

        let weakSelf = WeakRef(self)
        observation = MainActor.assumeIsolated {
            terminal.observeOscEvents(codes: [Self.oscCode]) { event in
                let payload = event.payload
                DispatchQueue.main.async { weakSelf.value?.handle(payload) }
            }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.keyDown(event) ?? event
        }
        terminal.onCaretMayHaveMoved = { [weak self] in self?.reposition() }
    }

    func invalidate() {
        observation?.cancel()
        observation = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        terminal?.onCaretMayHaveMoved = nil
        hide()
    }

    deinit { invalidate() }

    // MARK: Shell reports

    private func handle(_ payload: [UInt8]) {
        let text = String(decoding: payload, as: UTF8.self)
        let parts = text.split(separator: ";", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        func decoded(_ s: String) -> String { s.removingPercentEncoding ?? s }

        switch parts.first {
        case "cmd" where parts.count >= 2:
            hide()
            running = (decoded(parts.dropFirst().joined(separator: ";")), directory())
            onCommandChange?(running?.command)
        case "done" where parts.count >= 2:
            if let run = running, let status = Int32(parts[1]) {
                CommandHistory.shared.record(command: run.command, directory: run.directory, exitStatus: status)
            }
            running = nil
            onCommandChange?(nil)
        case "buf" where parts.count == 3:
            let line = decoded(parts[2])
            if parts[1] == "1", enabled,
               let suggestion = CommandHistory.shared.suggestion(for: line, directory: directory()) {
                show(String(suggestion.dropFirst(line.count)))
            } else {
                hide()
            }
        default:
            break
        }
    }

    // MARK: Drawing

    private func show(_ text: String) {
        remainder = text
        ghost.text = text
        reposition()
    }

    private func hide() {
        remainder = ""
        ahead = nil
        ghost.isHidden = true
    }

    /// Puts the ghost text at the caret. The shell reports its line before
    /// it redraws it, so this runs again each time the caret moves.
    func reposition() {
        guard let terminal, !remainder.isEmpty, !terminal.isAlternateScreen else {
            ghost.isHidden = true
            return
        }
        let caretView = findCaret(in: terminal)
        // SwiftTerm takes the caret out of the view while the cursor is off
        // screen (scrolled back) or hidden.
        guard caretView == nil || caretView?.superview === terminal else {
            ghost.isHidden = true
            return
        }
        let caret = terminal.caretFrame
        guard caret.width > 0, caret.height > 0 else { ghost.isHidden = true; return }

        let cellWidth = caret.width
        // The shell reports its line before redrawing it, so the caret may
        // still be where it was before the last key.
        if let a = ahead, a.y != caret.minY || caret.minX >= a.x - 0.5 { ahead = nil }
        let x = ahead?.x ?? caret.minX
        let usable = terminal.bounds.width - NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay)
        let columns = Int(((usable - x) / cellWidth).rounded(.down))
        guard columns > 0 else { ghost.isHidden = true; return }
        ghost.visibleText = String(ghost.text.prefix(columns))
        ghost.frame = NSRect(x: x, y: caret.minY, width: CGFloat(columns) * cellWidth, height: caret.height)
        ghost.isHidden = false
        // Above the text, below the caret.
        if let caretView, caretView.superview === terminal {
            terminal.addSubview(ghost, positioned: .below, relativeTo: caretView)
        }
    }

    /// SwiftTerm doesn't expose its caret view; it's the subview of class
    /// CaretView. Watching its frame is how the ghost follows the cursor.
    private func findCaret(in terminal: NSView) -> NSView? {
        if let caret { return caret }
        guard let found = terminal.subviews.first(where: { String(describing: type(of: $0)).contains("CaretView") })
        else { return nil }
        caret = found
        found.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: found, queue: .main
        ) { [weak self] _ in self?.reposition() }
        return found
    }

    // MARK: Keys

    private func keyDown(_ event: NSEvent) -> NSEvent? {
        guard !remainder.isEmpty, !ghost.isHidden, let terminal,
              event.window === terminal.window, terminal.window?.firstResponder === terminal,
              !terminal.hasMarkedText()
        else { return event }

        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        let right = event.keyCode == 124, end = event.keyCode == 119

        if (right && mods.isEmpty) || (end && mods.isEmpty) || (key == "f" && mods == .control) {
            accept(remainder)
            return nil
        }
        if right && mods == .option {
            accept(Self.nextWord(of: remainder))
            return nil
        }

        // Typing what the suggestion says next: keep showing the rest, a
        // cell further on, until the shell's report catches up.
        if mods.subtracting(.shift).isEmpty, let typed = event.characters, !typed.isEmpty,
           typed.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }),
           remainder.hasPrefix(typed), remainder.count > typed.count {
            remainder.removeFirst(typed.count)
            ahead = NSPoint(x: ghost.frame.minX + CGFloat(typed.count) * terminal.caretFrame.width,
                            y: ghost.frame.minY)
            ghost.text = remainder
            reposition()
        } else {
            hide()
        }
        return event
    }

    private func accept(_ text: String) {
        guard let terminal, !text.isEmpty else { return }
        let next = NSPoint(x: ghost.frame.minX + CGFloat(text.count) * terminal.caretFrame.width,
                           y: ghost.frame.minY)
        hide()
        ahead = next
        terminal.send(data: ArraySlice(Array(text.utf8)))
    }

    /// Leading spaces and the word after them, stopping after a `/` so paths
    /// go one directory at a time.
    static func nextWord(of text: String) -> String {
        var out = ""
        var inWord = false
        for ch in text {
            if ch == " " {
                if inWord { break }
            } else {
                inWord = true
            }
            out.append(ch)
            if ch == "/" && inWord && out.trimmingCharacters(in: .whitespaces).count > 1 { break }
        }
        return out
    }
}

private final class WeakRef<T: AnyObject>: @unchecked Sendable {
    weak var value: T?
    init(_ value: T) { self.value = value }
}

/// The dim suggestion text, one line in the terminal's font.
final class GhostTextView: NSView {
    var text = ""
    var visibleText = "" { didSet { needsDisplay = true } }
    var font: NSFont = .monospacedSystemFont(ofSize: 11, weight: .regular) { didSet { needsDisplay = true } }
    var color: NSColor = .gray { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to the terminal

    override func draw(_ dirtyRect: NSRect) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        // Same baseline as a terminal cell: the line box is ascender − descender + leading.
        let lineHeight = font.ascender - font.descender + font.leading
        let y = max(0, (bounds.height - lineHeight) / 2)
        (visibleText as NSString).draw(at: NSPoint(x: 0, y: y), withAttributes: attrs)
    }
}
