# vtx Terminal Emulator for MacOS
A minimalistic terminal emulator for MacOS inspired by urxvt with native features for cloud engineers.

## Tech Stack

- **Swift 5.9** (Swift Package Manager, `swift-tools-version:5.9`), single executable target `vtx`.
- **AppKit** for windows, menus, views and split panes; **SwiftUI** only for the Settings form (`SettingsView.swift`), hosted in an `NSWindowController`. **Combine** for `Config` change observation.
- **[SwiftTerm](https://github.com/migueldeicaza/SwiftTerm)** for terminal emulation and the PTY (`LocalProcessTerminalView`).
- **[swift-cmark](https://github.com/swiftlang/swift-cmark)** (cmark-gfm) renders GitHub-flavored Markdown to HTML for the Markdown preview.
- These two are the only direct dependencies; `Package.resolved` also pins their transitive deps.
- **Target: macOS 13+**. Builds with the Command Line Tools; Xcode is not required and there is no `.xcodeproj`.
- **WebKit** (`WKWebView`) only for the Markdown preview (`MarkdownPane.swift`), with the page's own JavaScript turned off; vtx updates the page itself through `callAsyncJavaScript`.
- No Electron, no third-party UI libraries, and no web views anywhere but the Markdown preview. Keep it that way.

## Commands

```sh
swift build                  # debug build -> .build/debug/vtx
swift build -c release       # release build
./build-app.sh               # release build, bundle and ad-hoc sign -> build/vtx.app
./build-app.sh --install     # same, then copy to /Applications/vtx.app
open build/vtx.app           # run the bundled app
./make-icon.sh               # regenerate Resources/AppIcon.icns from AppIcon.svg (needs: brew install librsvg)
```

`build-app.sh` writes `Info.plist` inline (bundle id `dev.vtx.terminal`, version strings); edit it there, there is no separate plist file.

## Code Style

- Follow the existing code; there is no SwiftLint or swift-format config. 4-space indentation.
- Classes are `final` unless they must be subclassed. Use caseless `enum`s as namespaces for stateless helpers (`CommandMenu`, `HistoryMenu`, `ShellIntegration`).
- Group members with `// MARK: Section` comments (no dash).
- Every type and non-trivial function gets a `///` doc comment that explains *why* and how it fits the app, not just what it does. Keep comments in plain, concise prose like the existing ones.
- UI work happens on the main thread: hop back with `DispatchQueue.main.async { [weak self] in ... }`. Background file I/O uses a private serial queue (see `CommandHistory.io`).
- Use `[weak self]` in closures stored by AppKit, SwiftTerm or event monitors.
- Shared state is a singleton where it is truly global (`Config.shared`); otherwise pass dependencies through initializers or delegates (`TerminalPaneDelegate`).
- No `print` debugging left in committed code.
- Shell integration scripts are Swift string literals in `ShellIntegration.swift`; keep them POSIX/zsh/bash/fish-correct and prefix builtins (`builtin printf`) so user aliases can't break them.

## Project Structure

```
Package.swift            SwiftPM manifest (target path: Sources/VTX)
Sources/VTX/
  main.swift                     Entry point: NSApplication setup, AutoFill defaults
  AppDelegate.swift              Lifecycle, menu bar, windows
  TerminalWindowController.swift Window chrome, split tree, pane focus, divider moves
  Pane.swift                     Base class for split-tree leaves: title bar and content
  TerminalPane.swift             One shell: terminal view, title bar, Shell-menu commands
  MarkdownPane.swift             Markdown preview opened by `vmd`: cmark-gfm rendering, file watching
  TitleBar.swift                 Strip above each pane: running command, directory menu
  CommandMenu.swift              Right-click menu (~/.config/vtx/menu), plus VTXTerminalView subclass
  HistoryMenu.swift              Recent commands to replay (menu bar, right-click, ⌘Y)
  Autosuggest.swift              Dim suggestion text at the prompt and its keys
  CommandHistory.swift           Recorded commands (history.jsonl) and suggestion ranking
  ShellIntegration.swift         Shell launch, env, OSC 7 / OSC 6973 hook scripts
  TerminalProfile.swift          Reads Terminal.app's default profile colors
  Config.swift / SettingsView.swift  Persistent settings (UserDefaults) and their form
Resources/               AppIcon.svg (source) and AppIcon.icns (generated)
build-app.sh, make-icon.sh
```

Runtime files: shell scripts in `~/Library/Application Support/vtx/shell-integration`, history in `~/Library/Application Support/vtx/history.jsonl`, the user's menu in `~/.config/vtx/menu`, settings in `UserDefaults` (`dev.vtx.terminal`).

## Important Rules

- **Minimalism is the product.** No tabs, sidebars, accounts, telemetry or IDE features. A new feature must earn its place; when unsure, ask before adding it.
- **Never modify the user's dotfiles or shell history.** Shell integration is injected at launch (zsh `ZDOTDIR` bootstrap, bash `--rcfile`, fish `vendor_conf.d`) and must load the user's own startup files unchanged. `~/.zsh_history` is read-only.
- The working directory comes from the shell via **OSC 7**; command/exit/edit-line reports use vtx's private **OSC 6973** (`cmd`, `done`, `buf`); the shell's `vmd` asks for a Markdown preview with `md-open` / `md-close`. Don't add polling of the process tree or filesystem.
- **Keyboard shortcuts:** check for collisions with system-wide macOS shortcuts and with what terminal programs need (e.g. ⌘D/⇧⌘D are taken by the system). Shortcuts without ⌘ reach the terminal first, so they must be caught in the window's local key monitor. ⌥ is Meta.
- Respect full-screen programs (vim, less, tmux): shell shortcuts beep instead of typing, and right-click goes to programs with mouse reporting on (Shift for the menu).
- Colors default to the Terminal.app default profile and follow light/dark mode; settings are overrides and apply live to every window.
- **Keep `README.md` in sync** with any user-visible change: features, the keyboard shortcut tables, the menu file format, and the Source layout table.

## Testing

- There is no test target yet. At minimum, `swift build` must succeed with no new warnings before committing.
- Verify changes by running the app (`./build-app.sh && open build/vtx.app`) and exercising the feature by hand: splits and closing panes, focus and divider keys, the right-click and History menus, autosuggestions in zsh, and Settings applying live.
- Changes to `ShellIntegration.swift` must be checked in **zsh, bash and fish**, including that the user's own startup files still load and the working directory updates on `cd`.
- If you add logic that is testable without AppKit (menu file parsing, history ranking), consider adding a `vtxTests` test target with XCTest and running it with `swift test`.

## Git Workflow

- `main` is the primary branch; remote is `origin` (github.com/kaugm/vtx). Branch for larger features.
- Commit only when asked. One logical change per commit.
- Commit messages: a short imperative subject with no trailing period (e.g. `Move pane dividers with Control-Option arrows`), a blank line, then a plain-prose body explaining what changed and why, wrapped at ~72 columns. Spell out key names in commit messages (Control-Option, Cmd-Y).
- Don't commit build output (`.build/`, `build/`, `*.app`) or `.DS_Store`; they are in `.gitignore`.
