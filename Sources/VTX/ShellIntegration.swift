import Foundation

/// Builds the command line and environment for the shell, injecting a tiny
/// integration script that reports the working directory with OSC 7
/// (`ESC ] 7 ; file://host/path BEL`) from the shell's own hooks. No polling.
///
/// - zsh:  ZDOTDIR points at a bootstrap `.zshenv` which restores the user's
///         ZDOTDIR, sources their `.zshenv`, then adds chpwd/precmd hooks.
///         The rest of the user's startup files load normally.
/// - bash: started with `--rcfile`, which replays login startup files and
///         prepends to PROMPT_COMMAND.
/// - fish: a vendor_conf.d snippet found through XDG_DATA_DIRS.
enum ShellIntegration {
    struct Launch {
        let executable: String
        let args: [String]
        let execName: String
        let environment: [String]
    }

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("vtx/shell-integration", isDirectory: true)
    }

    /// Writes the integration scripts. Called once at launch; cheap and keeps
    /// the files in sync with the app version.
    static func install() {
        let files: [(String, String)] = [
            ("zsh/.zshenv", zshEnv),
            ("zsh/vtx-integration.zsh", zshIntegration),
            ("bash/vtx.bash", bashRC),
            ("fish/fish/vendor_conf.d/vtx.fish", fishConf),
        ]
        let fm = FileManager.default
        for (path, contents) in files {
            let url = directory.appendingPathComponent(path)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? contents.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func loginShell() -> String {
        if let pw = getpwuid(getuid()), let sh = pw.pointee.pw_shell {
            let path = String(cString: sh)
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        if let env = ProcessInfo.processInfo.environment["SHELL"],
           FileManager.default.isExecutableFile(atPath: env) { return env }
        return "/bin/zsh"
    }

    static func launch(shell configured: String) -> Launch {
        let shell = configured.isEmpty || !FileManager.default.isExecutableFile(atPath: configured)
            ? loginShell() : configured
        let name = (shell as NSString).lastPathComponent
        let dir = directory.path

        var env = ProcessInfo.processInfo.environment
        // Values inherited from however the app was launched that would
        // confuse the child shell.
        for key in ["TERM_SESSION_ID", "ITERM_SESSION_ID", "TERM_PROGRAM_VERSION",
                    "__CFBundleIdentifier", "XPC_SERVICE_NAME", "OLDPWD"] {
            env.removeValue(forKey: key)
        }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "vtx"
        env["SHELL"] = shell
        env["HOME"] = env["HOME"] ?? NSHomeDirectory()
        env["PWD"] = NSHomeDirectory()
        if env["LANG"] == nil && env["LC_ALL"] == nil && env["LC_CTYPE"] == nil {
            env["LANG"] = "en_US.UTF-8"
        }

        var args: [String] = []
        // A leading dash in argv[0] makes zsh/fish/sh start as a login shell,
        // like Terminal.app does.
        var execName = "-" + name

        switch name {
        case "zsh":
            if let orig = env["ZDOTDIR"] { env["VTX_ORIG_ZDOTDIR"] = orig }
            env["ZDOTDIR"] = dir + "/zsh"
            env["VTX_INTEGRATION_DIR"] = dir
        case "bash":
            // --rcfile only applies to non-login interactive shells; the rc
            // file sources the login files itself.
            args = ["--rcfile", dir + "/bash/vtx.bash", "-i"]
            execName = name
        case "fish":
            let existing = env["XDG_DATA_DIRS"] ?? "/usr/local/share:/usr/share"
            env["XDG_DATA_DIRS"] = dir + "/fish:" + existing
        default:
            break
        }

        let envList = env.map { "\($0.key)=\($0.value)" }
        return Launch(executable: shell, args: args, execName: execName, environment: envList)
    }

    // MARK: Scripts

    private static let zshEnv = #"""
    # vtx shell integration bootstrap. Restores the user's ZDOTDIR so the
    # remaining startup files (.zprofile, .zshrc, .zlogin) load as usual.
    if [[ -n "${VTX_ORIG_ZDOTDIR+x}" ]]; then
      ZDOTDIR="$VTX_ORIG_ZDOTDIR"
      unset VTX_ORIG_ZDOTDIR
    else
      unset ZDOTDIR
    fi
    {
      [[ -r "${ZDOTDIR:-$HOME}/.zshenv" ]] && builtin source "${ZDOTDIR:-$HOME}/.zshenv"
    } always {
      if [[ -o interactive && -n "$VTX_INTEGRATION_DIR" ]]; then
        builtin source "$VTX_INTEGRATION_DIR/zsh/vtx-integration.zsh"
      fi
      unset VTX_INTEGRATION_DIR
    }
    """#

    /// zsh also tells vtx, with its own OSC 6973, what it needs for command
    /// suggestions (see `Autosuggest`):
    ///
    ///     OSC 6973 ; cmd ; <command>        a command line is about to run
    ///     OSC 6973 ; done ; <status>        it finished with this exit status
    ///     OSC 6973 ; buf ; <0|1> ; <line>   the line being edited; 1 when the
    ///                                       cursor is at its end and nothing
    ///                                       else is showing a suggestion
    ///
    /// All three shells define `vmd FILE`, which edits a Markdown file with a
    /// rendered preview beside it (see `MarkdownPane`):
    ///
    ///     OSC 6973 ; md-open ; <path>       before the editor starts
    ///     OSC 6973 ; md-close ; <path>      after it exits
    ///
    /// Text is percent-encoded: `%` and control characters only.
    private static let zshIntegration = #"""
    _vtx_enc() {
      local s=${1//\%/%25}
      s=${s//$'\e'/%1B}; s=${s//$'\a'/%07}; s=${s//$'\n'/%0A}
      s=${s//$'\r'/%0D}; s=${s//$'\t'/%09}
      REPLY=$s
    }

    # Runs first among precmd hooks, so $? is still the command's status.
    _vtx_status() {
      local st=$?
      if [[ -n $_vtx_ran ]]; then
        builtin printf '\e]6973;done;%d\a' $st
        unset _vtx_ran
      fi
    }
    _vtx_preexec() {
      _vtx_ran=1
      _vtx_enc "$1"
      builtin printf '\e]6973;cmd;%s\a' "$REPLY"
    }

    # Reports the edit line before each redraw. Not when vi command mode,
    # a selection or a multi-line edit is active, or when another plugin
    # (zsh-autosuggestions) already shows text after the cursor.
    _vtx_report() {
      emulate -L zsh
      local ok=0
      if [[ $KEYMAP != vicmd && -z $POSTDISPLAY && $REGION_ACTIVE != 1
            && $CURSOR -eq ${#BUFFER} && $BUFFER != *$'\n'* ]]; then
        ok=1
      fi
      _vtx_enc "$BUFFER"
      builtin printf '\e]6973;buf;%d;%s\a' $ok "$REPLY"
    }
    _vtx_finish() {
      builtin printf '\e]6973;buf;0;\a'
    }
    # Added at the first prompt, after .zshrc, so frameworks that define
    # zle-line-* widgets the old way don't replace these hooks.
    _vtx_zle_setup() {
      add-zsh-hook -d precmd _vtx_zle_setup
      [[ -o zle ]] || return
      autoload -Uz add-zle-hook-widget || return
      add-zle-hook-widget line-pre-redraw _vtx_report
      add-zle-hook-widget line-finish _vtx_finish
    }

    # Reports the working directory to vtx via OSC 7.
    _vtx_osc7() {
      emulate -L zsh
      local LC_ALL=C str="$PWD" out="" c hex i
      for (( i = 1; i <= ${#str}; i++ )); do
        c="${str[i]}"
        case "$c" in
          [a-zA-Z0-9/._~-]) out+="$c" ;;
          *) builtin printf -v hex '%%%02X' "'$c"; out+="$hex" ;;
        esac
      done
      builtin printf '\e]7;file://%s%s\a' "${HOST}" "$out"
    }
    autoload -Uz add-zsh-hook
    add-zsh-hook precmd _vtx_status
    add-zsh-hook preexec _vtx_preexec
    add-zsh-hook chpwd _vtx_osc7
    add-zsh-hook precmd _vtx_osc7
    add-zsh-hook precmd _vtx_zle_setup

    # vmd FILE: edit a Markdown file with a live preview on the right.
    vmd() {
      emulate -L zsh
      if (( $# != 1 )); then
        print -u2 "usage: vmd FILE"
        return 2
      fi
      _vtx_enc "${1:a}"
      local enc=$REPLY st
      builtin printf '\e]6973;md-open;%s\a' "$enc"
      ${=${EDITOR:-vim}} "$1"
      st=$?
      builtin printf '\e]6973;md-close;%s\a' "$enc"
      return $st
    }
    """#

    private static let bashRC = #"""
    # vtx: replay login shell startup, then report cwd via OSC 7.
    [ -r /etc/profile ] && . /etc/profile
    if [ -r ~/.bash_profile ]; then . ~/.bash_profile
    elif [ -r ~/.bash_login ]; then . ~/.bash_login
    elif [ -r ~/.profile ]; then . ~/.profile
    fi
    _vtx_osc7() {
      local LC_ALL=C s="$PWD" out="" c i
      for (( i = 0; i < ${#s}; i++ )); do
        c="${s:i:1}"
        case "$c" in
          [a-zA-Z0-9/._~-]) out+="$c" ;;
          *) printf -v c '%%%02X' "'$c"; out+="$c" ;;
        esac
      done
      printf '\e]7;file://%s%s\a' "$HOSTNAME" "$out"
    }
    PROMPT_COMMAND="_vtx_osc7${PROMPT_COMMAND:+;$PROMPT_COMMAND}"
    # vmd FILE: edit a Markdown file with a live preview on the right.
    vmd() {
      if [ $# -ne 1 ]; then echo "usage: vmd FILE" >&2; return 2; fi
      local f="$1" st
      case "$f" in /*) ;; *) f="$PWD/$f" ;; esac
      f=${f//%/%25}
      builtin printf '\e]6973;md-open;%s\a' "$f"
      ${EDITOR:-vim} "$1"
      st=$?
      builtin printf '\e]6973;md-close;%s\a' "$f"
      return $st
    }
    """#

    private static let fishConf = #"""
    # vtx: report cwd via OSC 7.
    status is-interactive; or exit
    function __vtx_osc7 --on-variable PWD
        printf '\e]7;file://%s%s\a' $hostname (string escape --style=url -- $PWD)
    end
    function __vtx_osc7_prompt --on-event fish_prompt
        __vtx_osc7
    end
    function vmd --description 'Edit a Markdown file with a live preview on the right'
        if test (count $argv) -ne 1
            echo "usage: vmd FILE" >&2
            return 2
        end
        set -l f $argv[1]
        string match -q -- '/*' $f; or set f $PWD/$f
        set -l enc (string replace -a -- % %25 $f)
        builtin printf '\e]6973;md-open;%s\a' $enc
        if set -q EDITOR
            eval $EDITOR (string escape -- $argv[1])
        else
            vim $argv[1]
        end
        set -l st $status
        builtin printf '\e]6973;md-close;%s\a' $enc
        return $st
    end
    """#
}
