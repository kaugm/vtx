# vtx

A minimal macOS terminal: a window, your shell, and a quiet bar showing the
working directory. Native AppKit, built on [SwiftTerm], no Electron, no tabs,
no sidebar, no account.

## Inspiration

vtx is modelled on [urxvt], the lean X11 terminal, and the habits of a tiling
Linux desktop: the terminal should be a plain rectangle of text that starts
instantly and stays out of the way. Most macOS terminals have grown into
IDE-like apps; vtx goes the other way and adds only what earns its place:

- the **working directory** always visible, reported by the shell itself
  rather than guessed;
- a **right-click command menu** in the style of [xmenu], driven by a plain
  text file;
- **fish-style suggestions** from your own history, without changing shells
  or installing plugins;
- **splits** for when one shell isn't enough, without a tab bar or a
  multiplexer.

It also respects what you already have: colors and cursor come from your
Terminal.app default profile, and your shell startup files load unchanged.

The name also nods to the DEC [VT100], the 1978 video terminal whose escape
sequences every terminal emulator, vtx included, still speaks.

## Features

- **Split panes.** Split in any direction; each pane runs its own shell, starts in
  the directory of the pane it was split from, and has its own title bar.
  Unfocused panes are dimmed. Closing a pane (or exiting its shell) collapses
  the split.
- **Title bar.** Shows the command running in the pane, or `vtx` at the
  prompt (your prompt already shows the directory). The running command is
  reported by the zsh integration; in bash and fish the bar always reads `vtx`.
  Hover for the current directory (`host:/path` for a remote shell that emits
  OSC 7, e.g. over ssh). Drag it to move the window, double-click to zoom,
  right-click to copy the path or reveal it in Finder.
- **Markdown preview.** `vmd README.md` edits the file in vim with a
  rendered preview on the right that updates on every save. See
  [Markdown preview](#markdown-preview).
- **Directory shortcuts.** `cd ..`, `cd -` and `cd ~` from the keyboard; they
  stay out of your shell history.
- **Command menu.** Right-click (or ⇧⌘P) for a menu of your own commands from
  `~/.config/vtx/menu`, with nesting, SF Symbol icons, and commands that run,
  pre-type, or run in the background. See [Command menu](#command-menu).
- **History menu.** Recent commands from vtx and `~/.zsh_history`, newest
  first, in the menu bar, the right-click menu and at the mouse with ⌘Y.
  Click one to run it again; hold ⌥ to type it without running so you can
  edit it first. A submenu lists commands run in the current directory.
- **Autosuggestions (zsh).** As you type, vtx shows the rest of a matching
  command in dim text. Suggestions prefer commands that succeeded in the
  current directory, then anywhere, then your existing `~/.zsh_history`.
  See [Autosuggestions](#autosuggestions).
- **Terminal.app colors.** Background, foreground, ANSI palette, selection and
  cursor come from your Terminal.app default profile, following light and dark
  mode. Any of them can be overridden in Settings.
- **Live settings.** Font, size, colors, cursor shape and blink, padding,
  shell and suggestions, all applied instantly to every window.
- **Shell integration** for zsh, bash and fish, installed automatically, with
  no edits to your dotfiles.

## Install

Requires macOS 13+ and the Swift toolchain (Command Line Tools are enough, no
Xcode needed).

```sh
git clone https://github.com/kaugm/vtx.git
cd vtx
./build-app.sh            # -> build/vtx.app
./build-app.sh --install  # also copies to /Applications
```

## Keyboard shortcuts

### Windows and panes

| Key | Action |
|---|---|
| ⌘N | New window |
| ⌃⌘ ← → ↑ ↓ | Split the pane; the new one appears on that side |
| ⌥⌘ ← → ↑ ↓ | Focus the pane in that direction (or click a pane) |
| ⌃⌥ ← → ↑ ↓ | Move the focused pane's divider two cells that way; with a divider on each side, the one on that side |
| ⌘W | Close pane (the window closes with its last pane) |
| ⇧⌘W | Close window |

### Shell

| Key | Action |
|---|---|
| ⌘↑ | `cd ..` |
| ⌘[ | `cd -` (previous directory) |
| ⇧⌘H | `cd ~` |
| ⇧⌘P | Command menu (same as right-click) |
| ⌘Y | History menu at the mouse |
| ⌥ (in the History menu) | Edit the chosen command before running it |
| ⌘K | Clear terminal (screen and scrollback) |
| ⌃⌘F | Reveal current directory in Finder |
| ⌃⌘C | Copy current directory path |

### Editing and view

| Key | Action |
|---|---|
| ⌘C / ⌘V / ⌘A | Copy / paste / select all |
| ⌘+ (or ⌘=) / ⌘- / ⌘0 | Bigger / smaller / default font size |
| ⌘, | Settings |
| ⌥ | Acts as Meta |

### App

| Key | Action |
|---|---|
| ⌘H | Hide vtx |
| ⌥⌘H | Hide other apps |
| ⌘Q | Quit vtx |

### Autosuggestions

| Key | Action |
|---|---|
| → / End / ⌃F | Accept the whole suggestion |
| ⌥→ | Accept the next word |

The `cd` shortcuts replace whatever is typed at the prompt, start with a space
(so `HIST_IGNORE_SPACE` / `ignorespace` keep them out of history), and beep
instead of typing while a full-screen program such as vim or less is open.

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

## Markdown preview

```sh
vmd CLAUDE.md
```

`vmd` splits the pane in half: the editor (`$EDITOR`, else vim) on the left
and a rendered preview of the file on the right. Every save re-renders the
preview, keeping its scroll position. Quitting the editor closes the preview
too. ⌥⌘ arrows move focus between the two, and ⌘W closes the preview on its own.

The preview supports GitHub-flavored Markdown: tables, task lists,
strikethrough, autolinks, footnotes and fenced code. YAML front matter, as in
a SKILL.md, is shown as a table. It uses your terminal's colors and font for
code. Relative images load from the file's folder. Links open in your browser.
Raw HTML such as `<details>` is shown, but scripts in the file never run. If
the file doesn't exist yet, the preview waits and shows it once the editor
first saves it.

`vmd` is defined by the shell integration in zsh, bash and fish. It asks vtx
for the preview with `OSC 6973 ; md-open ; <path>` and closes it with
`md-close`, so a preview is only opened for a shell on this Mac, not over ssh.

## Autosuggestions

vtx keeps its own history of commands with the directory they ran in and their
exit status (`~/Library/Application Support/vtx/history.jsonl`, up to 10,000
entries). A suggestion is the newest command that starts with what you've
typed and exited successfully, preferring the current directory. Until vtx has
history of its own it also reads `~/.zsh_history` (read only), so suggestions
work from the first day.

Suggestions need the zsh integration, which reports the edit line to vtx; bash
and fish don't show them. Nothing is shown while the cursor isn't at the end of
the line, in vi command mode, or when a plugin such as zsh-autosuggestions is
already showing one. Commands typed with a leading space are never recorded.
Turn suggestions off in Settings.

## Settings

⌘, opens a small form: font (any installed monospaced font, SF Mono by
default) and size; background, foreground, selection and cursor colors; cursor
style and blink; left, right and vertical padding; shell (empty means your
login shell); and suggestions. Colors you don't change come from your
Terminal.app profile. Settings apply live and persist in `UserDefaults`
(`dev.vtx.terminal`). **Restore Defaults** returns to the profile colors and
default font and padding.

## Working directory detection

The shell reports its directory with OSC 7 (`ESC ] 7 ; file://host/path BEL`)
from its own hooks: no polling. Scripts are written to
`~/Library/Application Support/vtx/shell-integration` at launch.

- **zsh**: `ZDOTDIR` points at a bootstrap `.zshenv` that restores your
  `ZDOTDIR`, sources your `.zshenv`, and adds `chpwd`/`precmd` hooks. The rest
  of your startup files load normally.
- **bash**: `--rcfile` replays the login files, then prepends to `PROMPT_COMMAND`.
- **fish**: a `vendor_conf.d` snippet found through `XDG_DATA_DIRS`.

## Source layout

| File | Responsibility |
|---|---|
| `AppDelegate.swift` | Lifecycle, menus, windows |
| `TerminalWindowController.swift` | Window chrome, split tree, pane focus |
| `Pane.swift` | What the split tree holds: a title bar and content |
| `TerminalPane.swift` | One shell: terminal view, title bar, Shell-menu commands |
| `MarkdownPane.swift` | Markdown preview: rendering, file watching |
| `TitleBar.swift` | Strip above each pane: running command, directory menu |
| `CommandMenu.swift` | Right-click command menu: file format, parsing, running |
| `HistoryMenu.swift` | Recent commands to replay (menu bar, right-click, ⌘Y) |
| `Autosuggest.swift` | Dim suggestion text at the prompt and its keys |
| `CommandHistory.swift` | Recorded commands and suggestion ranking |
| `ShellIntegration.swift` | Shell launch, environment, OSC 7 and prompt hooks |
| `TerminalProfile.swift` | Reads Terminal.app's default profile |
| `Config.swift` / `SettingsView.swift` | Persistent settings and their form |

[SwiftTerm]: https://github.com/migueldeicaza/SwiftTerm
[urxvt]: http://software.schmorp.de/pkg/rxvt-unicode.html
[xmenu]: https://github.com/phillbush/xmenu
[VT100]: https://en.wikipedia.org/wiki/VT100
