# vtx

A minimal macOS terminal in the spirit of urxvt: one window, the shell, and a
quiet bar showing the working directory. Built on AppKit + [SwiftTerm].

## Build

Requires the Swift toolchain (Command Line Tools are enough, no Xcode needed).

```sh
./build-app.sh            # -> build/vtx.app
./build-app.sh --install  # also copies to /Applications
```

## Use

| Key | Action |
|---|---|
| ⌘N | New window |
| ⌘D / ⇧⌘D | Split right (side by side) / split down (top and bottom); the new shell starts in the same directory |
| ⌥⌘ ← → ↑ ↓ | Move focus to the pane in that direction (or click a pane) |
| ⌘W / ⇧⌘W | Close pane (the window closes with its last pane) / close window |
| ⌘↑ / ⌘[ / ⇧⌘H | `cd ..` / `cd -` / `cd ~` |
| ⇧⌘P | Command menu (same as right-click) |
| ⌘K | Clear terminal (screen and scrollback; also at the bottom of the right-click menu) |
| ⇧⌘R / ⌥⌘C | Reveal directory in Finder / copy its path |
| ⌘C / ⌘V / ⌘A | Copy / paste / select all |
| ⌘+ / ⌘- / ⌘0 | Font size |
| ⌃⌘F | Full screen |
| ⌘, | Settings (font, colors, cursor, padding, shell) |

The `cd` shortcuts replace whatever is typed at the prompt, start with a space
(so `HIST_IGNORE_SPACE` / `ignorespace` keep them out of history), and beep
instead of typing while a full-screen program such as vim or less is open.

The directory bar drags the window, double-click zooms, right-click copies the
full path. Settings apply live and persist in `UserDefaults` (`dev.vtx.terminal`).
Option acts as Meta.

## Command menu

Right-click in the terminal for a menu of your own commands, configured like
[xmenu]: `~/.config/vtx/menu` (or `$XDG_CONFIG_HOME/vtx/menu`). If there is no
such file at launch, vtx writes one with examples for git, OpenTofu, the AWS
CLI, CloudFormation and kubectl. Edit it with any text editor.

```
IMG:list.bullet<TAB>List files<TAB>ls -la
Git
<TAB>Status<TAB>git status
<TAB>Commit…<TAB>>git commit -m ""

IMG:folder<TAB>Open in Finder<TAB>!open .
```

- Leading tabs nest items; a line without a command is a submenu.
- An empty line is a separator; `#` starts a comment.
- `IMG:` takes an SF Symbol name or an image path.
- `cmd` is typed and run, `>cmd` is typed but not run, `!cmd` runs in the
  background (login shell, in the terminal's directory). A trailing space
  after `>cmd` is kept, so `>git switch ` waits for the branch name.

The file is read on each right-click, so edits apply immediately. When a
program has mouse reporting on (vim, tmux), right-click goes to it; hold Shift
to get the menu.

## Layout

| File | Responsibility |
|---|---|
| `AppDelegate.swift` | Lifecycle, menus, windows |
| `TerminalWindowController.swift` | Window chrome, padding layout, SwiftTerm delegate |
| `DirectoryBar.swift` | Working-directory strip |
| `CommandMenu.swift` | Right-click command menu: file format, parsing, running |
| `ShellIntegration.swift` | Shell launch, environment, OSC 7 hooks |
| `Config.swift` / `SettingsView.swift` | Persistent settings and their form |

## Working directory detection

The shell reports its directory with OSC 7 (`ESC ] 7 ; file://host/path BEL`)
from its own hooks: no polling. Scripts are written to
`~/Library/Application Support/vtx/shell-integration` at launch.

- **zsh**: `ZDOTDIR` points at a bootstrap `.zshenv` that restores your
  `ZDOTDIR`, sources your `.zshenv`, and adds `chpwd`/`precmd` hooks. The rest
  of your startup files load normally.
- **bash**: `--rcfile` replays the login files, then prepends to `PROMPT_COMMAND`.
- **fish**: a `vendor_conf.d` snippet found through `XDG_DATA_DIRS`.

A remote shell that emits OSC 7 (e.g. over ssh) shows as `host:/path`.

[SwiftTerm]: https://github.com/migueldeicaza/SwiftTerm
[xmenu]: https://github.com/phillbush/xmenu
