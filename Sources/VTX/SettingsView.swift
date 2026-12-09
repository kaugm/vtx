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
                    Text("SF Mono").tag("")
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
                ColorPicker("Background", selection: color($config.background, config.backgroundColor), supportsOpacity: false)
                ColorPicker("Foreground", selection: color($config.foreground, config.foregroundColor), supportsOpacity: false)
                ColorPicker("Selection", selection: color($config.selection, config.selectionColor), supportsOpacity: false)
                ColorPicker("Cursor", selection: color($config.cursorColor, config.cursorNSColor), supportsOpacity: false)
                Picker("Cursor style", selection: $config.cursorShape) {
                    ForEach(CursorShape.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Blinking cursor", isOn: $config.cursorBlink)
            } footer: {
                Text(profileNote).font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Stepper(value: $config.paddingX, in: 0...80, step: 2) {
                    LabeledContent("Left padding", value: "\(Int(config.paddingX)) pt")
                }
                Stepper(value: $config.paddingRight, in: 0...80, step: 2) {
                    LabeledContent("Right padding", value: "\(Int(config.paddingRight)) pt")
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

            Section {
                Toggle("Suggest commands from history", isOn: $config.autosuggest)
            } footer: {
                Text("zsh only. Press → to accept a suggestion, ⌥→ to accept one word.")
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

    private var profileNote: String {
        let name = config.profile.name.map { "“\($0)”" } ?? "default"
        return "Colors you don't change come from your Terminal.app \(name) profile."
    }

    private func color(_ hex: Binding<String>, _ current: NSColor) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: current) },
            set: { hex.wrappedValue = NSColor($0).hexString })
    }
}

final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private init() {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
        window.title = "vtx Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }
}
