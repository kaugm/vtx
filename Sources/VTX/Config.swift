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
final class Config: ObservableObject {
    static let shared = Config()

    private let defaults = UserDefaults.standard

    /// Empty string means the system monospaced font.
    @Published var fontName: String { didSet { save("fontName", fontName) } }
    @Published var fontSize: Double { didSet { save("fontSize", fontSize) } }

    @Published var background: String { didSet { save("background", background) } }
    @Published var foreground: String { didSet { save("foreground", foreground) } }
    @Published var cursorColor: String { didSet { save("cursorColor", cursorColor) } }
    @Published var selection: String { didSet { save("selection", selection) } }

    @Published var cursorShape: CursorShape { didSet { save("cursorShape", cursorShape.rawValue) } }
    @Published var cursorBlink: Bool { didSet { save("cursorBlink", cursorBlink) } }

    @Published var paddingX: Double { didSet { save("paddingX", paddingX) } }
    @Published var paddingY: Double { didSet { save("paddingY", paddingY) } }

    /// Empty string means the user's login shell.
    @Published var shell: String { didSet { save("shell", shell) } }

    static let defaultFontSize = 13.0

    private init() {
        let d = UserDefaults.standard
        fontName = d.string(forKey: "fontName") ?? ""
        fontSize = d.object(forKey: "fontSize") as? Double ?? Config.defaultFontSize
        background = d.string(forKey: "background") ?? "#161719"
        foreground = d.string(forKey: "foreground") ?? "#D6D6D4"
        cursorColor = d.string(forKey: "cursorColor") ?? "#E8E8E6"
        selection = d.string(forKey: "selection") ?? "#3A3F4B"
        cursorShape = CursorShape(rawValue: d.string(forKey: "cursorShape") ?? "") ?? .block
        cursorBlink = d.object(forKey: "cursorBlink") as? Bool ?? false
        paddingX = d.object(forKey: "paddingX") as? Double ?? 18
        paddingY = d.object(forKey: "paddingY") as? Double ?? 16
        shell = d.string(forKey: "shell") ?? ""
    }

    private func save(_ key: String, _ value: Any) {
        defaults.set(value, forKey: key)
    }

    func resetAppearance() {
        for key in ["fontName", "fontSize", "background", "foreground", "cursorColor",
                    "selection", "cursorShape", "cursorBlink", "paddingX", "paddingY"] {
            defaults.removeObject(forKey: key)
        }
        let fresh = Config.makeDefaults()
        fontName = fresh.fontName; fontSize = fresh.fontSize
        background = fresh.background; foreground = fresh.foreground
        cursorColor = fresh.cursorColor; selection = fresh.selection
        cursorShape = fresh.cursorShape; cursorBlink = fresh.cursorBlink
        paddingX = fresh.paddingX; paddingY = fresh.paddingY
    }

    private static func makeDefaults() -> (fontName: String, fontSize: Double, background: String,
                                           foreground: String, cursorColor: String, selection: String,
                                           cursorShape: CursorShape, cursorBlink: Bool,
                                           paddingX: Double, paddingY: Double) {
        ("", defaultFontSize, "#161719", "#D6D6D4", "#E8E8E6", "#3A3F4B", .block, false, 18, 16)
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

    var backgroundColor: NSColor { NSColor(hex: background) ?? .black }
    var foregroundColor: NSColor { NSColor(hex: foreground) ?? .white }
    var cursorNSColor: NSColor { NSColor(hex: cursorColor) ?? .white }
    var selectionColor: NSColor { NSColor(hex: selection) ?? .selectedTextBackgroundColor }

    /// The 16 ANSI colors. 256-color and 24-bit sequences are handled by
    /// SwiftTerm; this only softens the base palette for dark backgrounds.
    static let ansiPalette: [String] = [
        "#1D1F21", "#CC6666", "#B5BD68", "#E6C547", "#81A2BE", "#B294BB", "#8ABEB7", "#C5C8C6",
        "#666666", "#FF7B7B", "#C9D57A", "#FFE36E", "#9EC3E0", "#D1B1DA", "#A3DCD5", "#EAEAEA",
    ]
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
