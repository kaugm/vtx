import AppKit

/// The color scheme of Terminal.app's default profile, read from its
/// preferences at launch. Colors the profile doesn't define fall back to what
/// Terminal.app itself uses for them: the Basic profile's appearance-aware
/// system colors and Terminal's built-in ANSI palette. Dynamic colors are
/// resolved against the current light/dark appearance when applied.
struct TerminalProfile {
    let name: String?
    let background: NSColor
    let foreground: NSColor
    let bold: NSColor?
    let cursor: NSColor
    let selection: NSColor
    let ansi: [NSColor]          // 16 entries: 8 normal, 8 bright
    let cursorShape: CursorShape
    let cursorBlink: Bool

    static let current = load()

    private static let ansiKeys = ["Black", "Red", "Green", "Yellow", "Blue", "Magenta", "Cyan", "White"]

    /// Terminal.app's built-in ANSI colors (used when a profile has none).
    private static let builtinANSI: [(Int, Int, Int)] = [
        (0, 0, 0), (194, 54, 33), (37, 188, 36), (173, 173, 39),
        (73, 46, 225), (211, 56, 211), (51, 187, 200), (203, 204, 205),
        (129, 131, 131), (252, 57, 31), (49, 231, 34), (234, 236, 35),
        (88, 51, 255), (249, 53, 248), (20, 240, 240), (233, 235, 235),
    ]

    private static func load() -> TerminalProfile {
        let prefs = UserDefaults(suiteName: "com.apple.Terminal")
        let name = prefs?.string(forKey: "Default Window Settings")
        let all = prefs?.dictionary(forKey: "Window Settings")
        let p = name.flatMap { all?[$0] as? [String: Any] } ?? [:]

        func color(_ key: String) -> NSColor? {
            guard let data = p[key] as? Data else { return nil }
            return (try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: data))?
                .withAlphaComponent(1)   // vtx has no window transparency
        }

        let names = ansiKeys.map { "ANSI\($0)Color" } + ansiKeys.map { "ANSIBright\($0)Color" }
        let ansi = names.enumerated().map { i, key in
            color(key) ?? {
                let (r, g, b) = builtinANSI[i]
                return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
            }()
        }

        // Terminal.app: 0 = block, 1 = underline, 2 = vertical bar.
        let shape: CursorShape
        switch p["CursorType"] as? Int ?? 0 {
        case 1: shape = .underline
        case 2: shape = .bar
        default: shape = .block
        }

        return TerminalProfile(
            name: name,
            background: color("BackgroundColor") ?? .textBackgroundColor,
            foreground: color("TextColor") ?? .textColor,
            bold: color("TextBoldColor"),
            cursor: color("CursorColor") ?? NSColor(srgbRed: 0.573, green: 0.573, blue: 0.573, alpha: 1),
            selection: color("SelectionColor") ?? .selectedTextBackgroundColor,
            ansi: ansi,
            cursorShape: shape,
            cursorBlink: p["CursorBlink"] as? Bool ?? false)
    }
}

extension NSColor {
    /// A concrete sRGB color for this (possibly dynamic) color under `appearance`.
    func resolved(for appearance: NSAppearance = NSApp.effectiveAppearance) -> NSColor {
        var out = self
        appearance.performAsCurrentDrawingAppearance {
            out = self.usingColorSpace(.sRGB) ?? self
        }
        return out
    }
}
