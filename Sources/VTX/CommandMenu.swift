import AppKit
import os
import SwiftTerm

/// The terminal's right-click menu, read from a plain-text file in the format
/// of xmenu (https://github.com/phillbush/xmenu):
///
///     Label<TAB>command
///     Submenu
///     <TAB>Nested label<TAB>command
///                                   (empty line: separator)
///     IMG:icon<TAB>Label<TAB>command
///
/// - Tabs set the nesting level. A line with no command opens a submenu that
///   holds the more indented lines below it.
/// - `IMG:` takes an image path or an SF Symbol name (`IMG:terminal`).
/// - Lines starting with `#` are comments.
///
/// What a command does depends on its first character:
/// - `cmd`   typed into the shell and run (followed by Return)
/// - `>cmd`  typed into the shell, not run, so you can finish it
/// - `!cmd`  run in the background by your login shell, in the terminal's
///           directory, outside the terminal (`!open .`)
///
/// The file is read on every right-click, so edits apply at once.
enum CommandMenu {
    enum Action: Equatable {
        case run(String)
        case type(String)
        case background(String)

        init(_ raw: String) {
            switch raw.first {
            case ">": self = .type(String(raw.dropFirst()))   // trailing space kept
            case "!": self = .background(raw.dropFirst().trimmingCharacters(in: .whitespaces))
            default: self = .run(raw.trimmingCharacters(in: .whitespaces))
            }
        }
    }

    indirect enum Entry: Equatable {
        case item(label: String, icon: String?, action: Action)
        case submenu(label: String, icon: String?, children: [Entry])
        case separator
    }

    static var fileURL: URL {
        let env = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]
        let base = env.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config", isDirectory: true)
        return base.appendingPathComponent("vtx/menu")
    }

    /// The parsed file, or nil when it doesn't exist or can't be read.
    static func load() -> [Entry]? {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return nil }
        return parse(text)
    }

    /// Writes the example menu if there is no file yet; returns its URL.
    @discardableResult
    static func ensureFile() -> URL {
        let url = fileURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? example.write(to: url, atomically: true, encoding: .utf8)
        }
        return url
    }

    // MARK: Parsing

    private struct Line {
        let depth: Int
        let fields: [String]   // label fields, then command; empty for a separator
    }

    static func parse(_ text: String) -> [Entry] {
        // Character.isNewline treats CRLF as one line break.
        let lines: [Line] = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).compactMap { raw in
            let depth = raw.prefix(while: { $0 == "\t" }).count
            let body = raw.dropFirst(depth)
            if body.trimmingCharacters(in: .whitespaces).isEmpty { return Line(depth: 0, fields: []) }
            if body.hasPrefix("#") { return nil }
            // Fields keep their spaces: a typed command may end in one on purpose.
            let fields = body.split(separator: "\t", omittingEmptySubsequences: true).map(String.init)
            return Line(depth: depth, fields: fields)
        }
        var index = 0
        return entries(lines, &index, depth: 0)
    }

    /// Consumes lines at `depth` (and their children) starting at `index`.
    private static func entries(_ lines: [Line], _ index: inout Int, depth: Int) -> [Entry] {
        var out: [Entry] = []
        while index < lines.count {
            let line = lines[index]
            if line.fields.isEmpty {
                // Blank line: separator, at the level of whatever comes next.
                let next = lines[(index + 1)...].first { !$0.fields.isEmpty }
                if let next, next.depth < depth { break }
                index += 1
                if next?.depth == depth, let last = out.last, last != .separator { out.append(.separator) }
                continue
            }
            if line.depth < depth { break }
            index += 1
            if line.depth > depth { continue }   // orphan indentation: skip

            var fields = line.fields
            var icon: String?
            if let first = fields.first, first.hasPrefix("IMG:") {
                icon = first.dropFirst(4).trimmingCharacters(in: .whitespaces)
                fields.removeFirst()
            }
            guard let label = fields.first?.trimmingCharacters(in: .whitespaces), !label.isEmpty else { continue }
            var command = fields.dropFirst().joined(separator: "\t")
            command = String(command.drop(while: { $0 == " " }))
            if command.trimmingCharacters(in: .whitespaces).isEmpty { command = "" }

            if index < lines.count, nextIsDeeperAfterBlanks(lines, index, depth) {
                out.append(.submenu(label: label, icon: icon,
                                    children: entries(lines, &index, depth: depth + 1)))
            } else if !command.isEmpty {
                out.append(.item(label: label, icon: icon, action: Action(command)))
            } else {
                out.append(.submenu(label: label, icon: icon, children: []))
            }
        }
        while out.last == .separator { out.removeLast() }
        return out
    }

    /// Whether the next non-blank line is nested under the current one.
    private static func nextIsDeeperAfterBlanks(_ lines: [Line], _ index: Int, _ depth: Int) -> Bool {
        lines[index...].first { !$0.fields.isEmpty }.map { $0.depth > depth } ?? false
    }

    // MARK: Building

    /// Adds `entries` to `menu`; each command item calls `target.action` with
    /// the `Action` as its represented object.
    static func add(_ entries: [Entry], to menu: NSMenu, target: AnyObject, action: Selector) {
        for entry in entries {
            switch entry {
            case .separator:
                menu.addItem(.separator())
            case let .item(label, icon, act):
                let item = NSMenuItem(title: label, action: action, keyEquivalent: "")
                item.target = target
                item.representedObject = act
                item.image = image(icon)
                item.toolTip = act.description
                menu.addItem(item)
            case let .submenu(label, icon, children):
                let item = NSMenuItem(title: label, action: nil, keyEquivalent: "")
                item.image = image(icon)
                let sub = NSMenu(title: label)
                add(children, to: sub, target: target, action: action)
                item.submenu = sub
                menu.addItem(item)
            }
        }
    }

    private static func image(_ spec: String?) -> NSImage? {
        guard let spec, !spec.isEmpty else { return nil }
        let path = (spec as NSString).expandingTildeInPath
        if FileManager.default.fileExists(atPath: path), let img = NSImage(contentsOfFile: path) {
            img.size = NSSize(width: 16, height: 16)
            return img
        }
        return NSImage(systemSymbolName: spec, accessibilityDescription: nil)
    }

    // MARK: Running

    /// Runs `command` detached through the login shell, so PATH matches a
    /// terminal even when vtx was started from Finder.
    static func runInBackground(_ command: String, directory: String?) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ShellIntegration.loginShell())
        p.arguments = ["-l", "-c", command]
        var isDir: ObjCBool = false
        if let directory, FileManager.default.fileExists(atPath: directory, isDirectory: &isDir), isDir.boolValue {
            p.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        } else {
            p.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            NSSound.beep()
        }
    }

    /// Written at launch when there is no file. Literal tabs: keep them.
    static let example = #"""
# vtx right-click menu. Same format as xmenu:
#   Label<TAB>command        nesting is set with leading TABs
#   Submenu                  (no command: holds the indented lines below)
#   IMG:symbol<TAB>Label<TAB>command   SF Symbol name or image path
#   (empty line)             separator
#
# Commands:
#   cmd    typed into the shell and run
#   >cmd   typed into the shell, not run, so you can finish it
#          (a trailing space is kept: ">git switch " waits for a name)
#   !cmd   run in the background in this terminal's directory
#
# Commands that change or delete things use > so you confirm with Return.
# Saved changes apply on the next right-click.

IMG:arrow.triangle.branch	Git
	Status	git status -sb
	Log	git log --oneline --graph --decorate -20
	Diff	git diff
	Diff staged	git diff --staged
	Branches	git branch -vv

	Fetch	git fetch --all --prune
	Pull (rebase)	git pull --rebase
	Push	>git push

	Add all	git add -A
	Commit…	>git commit -m 
	Amend…	>git commit --amend
	Switch branch…	>git switch 
	New branch…	>git switch -c 
	Stash	git stash push
	Stash pop	git stash pop

	Open remote in browser	!open "$(git remote get-url origin | sed -E 's#^git@([^:]+):#https://\1/#; s#\.git$##')"
IMG:square.stack.3d.up	OpenTofu
	Init	tofu init
	Init (upgrade)	tofu init -upgrade
	Validate	tofu validate
	Format	tofu fmt -recursive

	Plan	tofu plan
	Plan to file	tofu plan -out=tfplan
	Apply plan file…	>tofu apply tfplan
	Apply…	>tofu apply
	Destroy…	>tofu destroy

	Outputs	tofu output
	State list	tofu state list
	State show…	>tofu state show 
	Providers	tofu providers
	Workspaces	tofu workspace list
	Select workspace…	>tofu workspace select 
IMG:cloud	AWS
	Who am I	aws sts get-caller-identity
	Profiles	aws configure list-profiles
	Use profile…	>export AWS_PROFILE=
	SSO login	aws sso login

	S3
		Buckets	aws s3 ls
		List…	>aws s3 ls s3://
		Sync here to…	>aws s3 sync . s3://
	EC2
		Instances	aws ec2 describe-instances --query 'Reservations[].Instances[].[InstanceId,State.Name,InstanceType,PrivateIpAddress,Tags[?Key==`Name`]|[0].Value]' --output table
		Security groups	aws ec2 describe-security-groups --query 'SecurityGroups[].[GroupId,GroupName,VpcId]' --output table
		VPCs	aws ec2 describe-vpcs --query 'Vpcs[].[VpcId,CidrBlock,Tags[?Key==`Name`]|[0].Value]' --output table
	Lambda
		Functions	aws lambda list-functions --query 'Functions[].[FunctionName,Runtime,LastModified]' --output table
		Invoke…	>aws lambda invoke --cli-binary-format raw-in-base64-out --payload '{}' /dev/stdout --function-name 
	Logs
		Log groups	aws logs describe-log-groups --query 'logGroups[].logGroupName' --output table
		Tail…	>aws logs tail --follow --since 10m 

	Open console	!open https://console.aws.amazon.com/
IMG:square.3.layers.3d	CloudFormation
	Stacks	aws cloudformation list-stacks --stack-status-filter CREATE_COMPLETE UPDATE_COMPLETE UPDATE_ROLLBACK_COMPLETE ROLLBACK_COMPLETE IMPORT_COMPLETE --query 'StackSummaries[].[StackName,StackStatus,LastUpdatedTime]' --output table
	Describe stack…	>aws cloudformation describe-stacks --output table --stack-name 
	Stack events…	>aws cloudformation describe-stack-events --max-items 25 --query 'StackEvents[].[Timestamp,LogicalResourceId,ResourceStatus,ResourceStatusReason]' --output table --stack-name 
	Stack resources…	>aws cloudformation describe-stack-resources --query 'StackResources[].[LogicalResourceId,ResourceType,ResourceStatus]' --output table --stack-name 
	Stack outputs…	>aws cloudformation describe-stacks --query 'Stacks[0].Outputs[].[OutputKey,OutputValue]' --output table --stack-name 

	Validate template…	>aws cloudformation validate-template --template-body file://
	Lint (cfn-lint)…	>cfn-lint 
	Package…	>aws cloudformation package --template-file template.yaml --output-template-file packaged.yaml --s3-bucket 
	Deploy…	>aws cloudformation deploy --template-file template.yaml --capabilities CAPABILITY_IAM CAPABILITY_NAMED_IAM --stack-name 
	Detect drift…	>aws cloudformation detect-stack-drift --stack-name 
	Delete stack…	>aws cloudformation delete-stack --stack-name 
IMG:helm	kubectl
	Contexts	kubectl config get-contexts
	Use context…	>kubectl config use-context 
	Set namespace…	>kubectl config set-context --current --namespace=

	Pods	kubectl get pods -o wide
	Pods (all namespaces)	kubectl get pods -A
	Deployments	kubectl get deployments
	Services	kubectl get svc
	Ingresses	kubectl get ingress
	Nodes	kubectl get nodes -o wide
	Everything	kubectl get all
	Events	kubectl get events --sort-by=.lastTimestamp
	Top pods	kubectl top pods

	Describe pod…	>kubectl describe pod 
	Logs…	>kubectl logs -f --tail=100 
	Port-forward…	>kubectl port-forward svc/
	Apply file…	>kubectl apply -f 
	Restart deployment…	>kubectl rollout restart deployment/
	Rollout status…	>kubectl rollout status deployment/
	Delete pod…	>kubectl delete pod 

IMG:list.bullet	List files	ls -la
IMG:folder	Open in Finder	!open .
IMG:pencil	Edit in vim…	>vim 
"""#
}

extension CommandMenu.Action: CustomStringConvertible {
    var description: String {
        switch self {
        case .run(let c): return c
        case .type(let c): return "Type: \(c)"
        case .background(let c): return "Background: \(c)"
        }
    }
}

/// SwiftTerm's view, with the command menu on right-click. When a program
/// has turned on mouse reporting (vim, tmux…) SwiftTerm sends it the click
/// instead; hold Shift to get the menu there.
final class VTXTerminalView: LocalProcessTerminalView {
    var menuProvider: (() -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        menuProvider?() ?? super.menu(for: event)
    }

    /// macOS adds AutoFill (and on some versions Writing Tools) to the
    /// context menu of any text-input view. main.swift turns those off; this
    /// removes whatever still gets through, by title.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        for item in menu.items.reversed() {
            let title = item.title.lowercased()
            if ["autofill", "auto fill", "writing tools"].contains(where: title.contains) {
                menu.removeItem(item)
            }
        }
        // Tidy separators left behind.
        while menu.items.first?.isSeparatorItem == true { menu.removeItem(at: 0) }
        while menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
        var i = menu.items.count - 1
        while i > 0 {
            if menu.items[i].isSeparatorItem && menu.items[i - 1].isSeparatorItem { menu.removeItem(at: i) }
            i -= 1
        }
    }

    /// Control-click is a right-click on the Mac. Two-finger clicks already
    /// arrive as right-clicks; SwiftTerm's mouseDown doesn't open menus, so
    /// handle Control here, unless a program is tracking the mouse.
    override func mouseDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .control, currentMouseMode == .off, let menu = menu(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        // Clicking a pane focuses it, even when a program takes the click.
        if window?.firstResponder !== self { window?.makeFirstResponder(self) }
        super.mouseDown(with: event)
    }

    /// True while a full-screen program (vim, less, htop…) owns the
    /// alternate screen; shell shortcuts stay out of its way then.
    var isAlternateScreen: Bool { alternate.withLock { $0 } }
    private let alternate = OSAllocatedUnfairLock(initialState: false)

    override func bufferActivated(source: Terminal) {
        let alt = source.isCurrentBufferAlternate
        alternate.withLock { $0 = alt }
        super.bufferActivated(source: source)
        caretMayHaveMoved()
    }

    /// Called on the main thread after scrolling or a switch of screens,
    /// which can hide the caret without moving it.
    var onCaretMayHaveMoved: (() -> Void)?

    override func scrolled(source: TerminalView, position: Double) {
        super.scrolled(source: source, position: position)
        caretMayHaveMoved()
    }

    private func caretMayHaveMoved() {
        DispatchQueue.main.async { [weak self] in self?.onCaretMayHaveMoved?() }
    }
}
