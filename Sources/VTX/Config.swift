import AppKit
import Combine
import SwiftTerm

/// Cursor shape exposed in settings. Blinking is a separate flag.
enum CursorShape: String, CaseIterable, Identifiable {
    case block, underline, bar
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// Persistent appearance settings. Every property writes through to
/// UserDefaults on change; terminal windows observe `objectWillChange`
/// and re-apply, so edits take effect immediately.
///
/// Colors are overrides: an empty string means "use Terminal.app's default
/// profile" (see `TerminalProfile`).
final class Config: ObservableObject {
    static let shared = Config()

    private let defaults = UserDefaults.standard
    let profile = TerminalProfile.current

    /// Empty string means the system monospaced font, which is SF Mono.
    @Published var fontName: String { didSet { save("fontName", fontName) } }
    @Published var fontSize: Double { didSet { save("fontSize", fontSize) } }

    @Published var background: String { didSet { save("background", background) } }
    @Published var foreground: String { didSet { save("foreground", foreground) } }
    @Published var cursorColor: String { didSet { save("cursorColor", cursorColor) } }
    @Published var selection: String { didSet { save("selection", selection) } }

    @Published var cursorShape: CursorShape { didSet { save("cursorShape", cursorShape.rawValue) } }
    @Published var cursorBlink: Bool { didSet { save("cursorBlink", cursorBlink) } }

    /// Left padding. (Key kept as paddingX for existing preferences.)
    @Published var paddingX: Double { didSet { save("paddingX", paddingX) } }
    /// Right padding; 0 puts the scroll bar against the window edge.
    @Published var paddingRight: Double { didSet { save("paddingRight", paddingRight) } }
    @Published var paddingY: Double { didSet { save("paddingY", paddingY) } }

    /// Empty string means the user's login shell.
    @Published var shell: String { didSet { save("shell", shell) } }

    /// Dim suggestions from command history at the zsh prompt.
    @Published var autosuggest: Bool { didSet { save("autosuggest", autosuggest) } }

    static let defaultFontSize = 11.0
    static let defaultPadding = 48.0
    static let defaultPaddingRight = 0.0

    private static let appearanceKeys = ["fontName", "fontSize", "background", "foreground", "cursorColor",
                                         "selection", "cursorShape", "cursorBlink", "paddingX", "paddingRight", "paddingY"]

    private init() {
        let d = UserDefaults.standard
        fontName = d.string(forKey: "fontName") ?? ""
        fontSize = d.object(forKey: "fontSize") as? Double ?? Config.defaultFontSize
        background = d.string(forKey: "background") ?? ""
        foreground = d.string(forKey: "foreground") ?? ""
        cursorColor = d.string(forKey: "cursorColor") ?? ""
        selection = d.string(forKey: "selection") ?? ""
        cursorShape = CursorShape(rawValue: d.string(forKey: "cursorShape") ?? "") ?? profile.cursorShape
        cursorBlink = d.object(forKey: "cursorBlink") as? Bool ?? profile.cursorBlink
        paddingX = d.object(forKey: "paddingX") as? Double ?? Config.defaultPadding
        paddingRight = d.object(forKey: "paddingRight") as? Double ?? Config.defaultPaddingRight
        paddingY = d.object(forKey: "paddingY") as? Double ?? Config.defaultPadding
        shell = d.string(forKey: "shell") ?? ""
        autosuggest = d.object(forKey: "autosuggest") as? Bool ?? true
    }

    private func save(_ key: String, _ value: Any) {
        defaults.set(value, forKey: key)
    }

    /// Back to the Terminal.app profile colors and default font/padding.
    func resetAppearance() {
        fontName = ""; fontSize = Config.defaultFontSize
        background = ""; foreground = ""; cursorColor = ""; selection = ""
        cursorShape = profile.cursorShape; cursorBlink = profile.cursorBlink
        paddingX = Config.defaultPadding; paddingRight = Config.defaultPaddingRight
        paddingY = Config.defaultPadding
        Config.appearanceKeys.forEach(defaults.removeObject(forKey:))
    }

    // MARK: Derived values

    var font: NSFont {
        let size = CGFloat(fontSize)
        if !fontName.isEmpty, let f = NSFont(name: fontName, size: size) { return f }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    var cursorStyle: CursorStyle {
        switch (cursorShape, cursorBlink) {
        case (.block, true): return .blinkBlock
        case (.block, false): return .steadyBlock
        case (.underline, true): return .blinkUnderline
        case (.underline, false): return .steadyUnderline
        case (.bar, true): return .blinkBar
        case (.bar, false): return .steadyBar
        }
    }

    private func color(_ hex: String, _ fallback: NSColor) -> NSColor {
        NSColor(hex: hex) ?? fallback.resolved()
    }

    var backgroundColor: NSColor { color(background, profile.background) }
    var foregroundColor: NSColor { color(foreground, profile.foreground) }
    var cursorNSColor: NSColor { color(cursorColor, profile.cursor) }
    var selectionColor: NSColor { color(selection, profile.selection) }
    var ansiColors: [NSColor] { profile.ansi.map { $0.resolved() } }
}

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
                  green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255,
                  alpha: 1)
    }

    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        let r = Int((c.redComponent * 255).rounded())
        let g = Int((c.greenComponent * 255).rounded())
        let b = Int((c.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    var terminalColor: SwiftTerm.Color {
        let c = usingColorSpace(.sRGB) ?? self
        return SwiftTerm.Color(red: UInt16(c.redComponent * 65535),
                               green: UInt16(c.greenComponent * 65535),
                               blue: UInt16(c.blueComponent * 65535))
    }
}
