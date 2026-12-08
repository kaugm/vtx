# VTX

A minimal macOS terminal in the spirit of urxvt: one window, the shell, and a
quiet bar showing the working directory. Built on AppKit + [SwiftTerm].

## Build

Requires the Swift toolchain (Command Line Tools are enough, no Xcode needed).

```sh
./build-app.sh            # -> build/VTX.app
./build-app.sh --install  # also copies to /Applications
```

## Use

| Key | Action |
|---|---|
| ⌘N / ⌘W | New / close window |
| ⌘C / ⌘V / ⌘A | Copy / paste / select all |
| ⌘+ / ⌘- / ⌘0 | Font size |
| ⌃⌘F | Full screen |
| ⌘, | Settings (font, colors, cursor, padding, shell) |

The directory bar drags the window, double-click zooms, right-click copies the
full path. Settings apply live and persist in `UserDefaults` (`dev.vtx.terminal`).
Option acts as Meta.

## Layout

| File | Responsibility |
|---|---|
| `AppDelegate.swift` | Lifecycle, menus, windows |
| `TerminalWindowController.swift` | Window chrome, padding layout, SwiftTerm delegate |
| `DirectoryBar.swift` | Working-directory strip |
| `ShellIntegration.swift` | Shell launch, environment, OSC 7 hooks |
| `Config.swift` / `SettingsView.swift` | Persistent settings and their form |

## Working directory detection

The shell reports its directory with OSC 7 (`ESC ] 7 ; file://host/path BEL`)
from its own hooks: no polling. Scripts are written to
`~/Library/Application Support/VTX/shell-integration` at launch.

- **zsh**: `ZDOTDIR` points at a bootstrap `.zshenv` that restores your
  `ZDOTDIR`, sources your `.zshenv`, and adds `chpwd`/`precmd` hooks. The rest
  of your startup files load normally.
- **bash**: `--rcfile` replays the login files, then prepends to `PROMPT_COMMAND`.
- **fish**: a `vendor_conf.d` snippet found through `XDG_DATA_DIRS`.

A remote shell that emits OSC 7 (e.g. over ssh) shows as `host:/path`.

[SwiftTerm]: https://github.com/migueldeicaza/SwiftTerm
