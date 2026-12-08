import AppKit
import SwiftUI

/// The whole configuration surface: one small form, changes apply live.
struct SettingsView: View {
    @ObservedObject var config = Config.shared

    private static let monospacedFonts: [String] = {
        let names = NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted()
    }()

    var body: some View {
        Form {
            Section {
                Picker("Font", selection: $config.fontName) {
                    Text("System Monospaced").tag("")
                    Divider()
                    ForEach(Self.monospacedFonts, id: \.self) { name in
                        Text(NSFont(name: name, size: 12)?.displayName ?? name).tag(name)
                    }
                }
                Stepper(value: $config.fontSize, in: 8...36, step: 1) {
                    LabeledContent("Size", value: "\(Int(config.fontSize)) pt")
                }
            }

            Section {
                ColorPicker("Background", selection: color($config.background), supportsOpacity: false)
                ColorPicker("Foreground", selection: color($config.foreground), supportsOpacity: false)
                ColorPicker("Selection", selection: color($config.selection), supportsOpacity: false)
                ColorPicker("Cursor", selection: color($config.cursorColor), supportsOpacity: false)
                Picker("Cursor style", selection: $config.cursorShape) {
                    ForEach(CursorShape.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Blinking cursor", isOn: $config.cursorBlink)
            }

            Section {
                Stepper(value: $config.paddingX, in: 0...80, step: 2) {
                    LabeledContent("Horizontal padding", value: "\(Int(config.paddingX)) pt")
                }
                Stepper(value: $config.paddingY, in: 0...80, step: 2) {
                    LabeledContent("Vertical padding", value: "\(Int(config.paddingY)) pt")
                }
            }

            Section {
                TextField("Shell", text: $config.shell,
                          prompt: Text(ShellIntegration.loginShell()))
                Text("Leave empty to use your login shell. Applies to new windows.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("Restore Defaults") { config.resetAppearance() }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize()
    }

    private func color(_ hex: Binding<String>) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: NSColor(hex: hex.wrappedValue) ?? .black) },
            set: { hex.wrappedValue = NSColor($0).hexString })
    }
}

final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private init() {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
        window.title = "VTX Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }
}
