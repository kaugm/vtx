import AppKit
import WebKit
import cmark_gfm
import cmark_gfm_extensions

/// A read-only, rendered view of a Markdown file that follows the file as it
/// is saved. Opened by the shell's `vmd` beside the pane running the editor
/// (its `owner`), and closed when the editor exits.
///
/// The page is rendered with cmark-gfm (tables, task lists, strikethrough,
/// autolinks, footnotes) into a `WKWebView` styled with the terminal's own
/// font and colors. YAML front matter, as in a SKILL.md, is shown as a table.
/// The page's own scripts are off; vtx swaps the rendered HTML in itself, so
/// the scroll position survives every save.
final class MarkdownPane: Pane, WKNavigationDelegate {
    let path: String
    /// The terminal pane whose `vmd` opened this preview.
    weak var owner: TerminalPane?

    private let web: WKWebView
    private var watcher: FileWatcher?
    private let pageURL: URL
    private var pageLoaded = false
    /// The last rendered body, and the theme CSS, waiting for the page.
    private var body = ""
    private var themeCSS = ""
    private var lastText: String??
    private var reloadScheduled = false

    init(path: String, owner: TerminalPane) {
        self.path = path
        self.owner = owner

        let configuration = WKWebViewConfiguration()
        // Scripts in the document (raw HTML in the Markdown) never run;
        // vtx's own calls below still do.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        web = WKWebView(frame: .zero, configuration: configuration)
        web.setValue(false, forKey: "drawsBackground")   // no white flash before the first paint
        pageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("vtx-markdown", isDirectory: true)
            .appendingPathComponent(UUID().uuidString + ".html")

        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        web.navigationDelegate = self
        addSubview(web)
        addSubview(bar)

        let name = (path as NSString).lastPathComponent
        bar.setCommand(name)
        bar.setDirectory(path, host: nil)

        themeCSS = Self.css(for: Config.shared)
        reload()
        loadPage()
        watcher = FileWatcher(path: path) { [weak self] in self?.scheduleReload() }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var title: String { (path as NSString).lastPathComponent }

    override var localDirectory: String? { (path as NSString).deletingLastPathComponent }

    override func focus() {
        window?.makeFirstResponder(web)
    }

    override func terminate() {
        watcher?.stop()
        watcher = nil
        web.navigationDelegate = nil
        try? FileManager.default.removeItem(at: pageURL)
    }

    override func dimmedDidChange() {
        web.alphaValue = isDimmed ? 0.55 : 1
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        let b = bounds
        bar.frame = NSRect(x: 0, y: 0, width: b.width, height: TitleBar.height)
        let top = TitleBar.height
        web.frame = NSRect(x: 0, y: top, width: b.width, height: max(0, b.height - top))
    }

    // MARK: Appearance

    override func apply(_ config: Config, split: Bool) {
        fillColor = config.backgroundColor
        bar.setTextColor(config.foregroundColor)
        let css = Self.css(for: config)
        guard css != themeCSS else { return }
        themeCSS = css
        if pageLoaded {
            run("document.getElementById('vtx-theme').textContent = css", ["css": css])
        }
    }

    private static func css(for config: Config) -> String {
        let bg = config.backgroundColor, fg = config.foregroundColor
        let dark = bg.luminance < 0.5
        let ansi = config.ansiColors
        let link = ansi.count > 12 ? (dark ? ansi[12] : ansi[4]) : NSColor.linkColor
        let mono = config.fontName.isEmpty ? "ui-monospace" : "\"\(config.font.familyName ?? config.fontName)\""
        let size = max(13, config.fontSize + 1)
        return """
        :root {
          color-scheme: \(dark ? "dark" : "light");
          --bg: \(bg.hexString); --fg: \(fg.hexString); --link: \(link.hexString);
          --muted: \(fg.css(alpha: 0.6)); --rule: \(fg.css(alpha: 0.16)); --tint: \(fg.css(alpha: 0.06));
          --mono: \(mono), ui-monospace, Menlo, monospace;
          --pad-x: \(max(16, Int(config.paddingX)))px;
        }
        body { font-size: \(size)px; }
        """
    }

    // MARK: Content

    /// Reads and renders the file now; the watcher calls `scheduleReload`
    /// so that a burst of events (write, then rename) renders once.
    private func scheduleReload() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.reloadScheduled = false
            self?.reload()
        }
    }

    private func reload() {
        let text = Self.read(path)
        if let last = lastText, last == text { return }
        lastText = .some(text)
        if let text {
            body = MarkdownRenderer.html(text)
        } else {
            body = "<p class=\"vtx-missing\">\(MarkdownRenderer.escape((path as NSString).lastPathComponent)) "
                + "doesn’t exist yet. It appears here when the editor saves it.</p>"
        }
        if pageLoaded {
            run("document.getElementById('vtx-content').innerHTML = html", ["html": body])
        }
    }

    private static func read(_ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }

    private func run(_ script: String, _ arguments: [String: Any]) {
        web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { _ in }
    }

    /// Writes the page (theme, content and base URL for relative images)
    /// to a temporary file and loads it, with read access to the disk so
    /// images next to the Markdown file show.
    private func loadPage() {
        let base = URL(fileURLWithPath: (path as NSString).deletingLastPathComponent, isDirectory: true)
        let html = """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8">
        <base href="\(MarkdownRenderer.escape(base.absoluteString))">
        <style>\(Self.baseCSS)</style>
        <style id="vtx-theme">\(themeCSS)</style>
        </head><body><main id="vtx-content">\(body)</main></body></html>
        """
        do {
            try FileManager.default.createDirectory(at: pageURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try html.write(to: pageURL, atomically: true, encoding: .utf8)
            web.loadFileURL(pageURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        } catch {
            web.loadHTMLString(html, baseURL: base)
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded = true
        // Catch up on anything that changed while the page was loading.
        run("""
            document.getElementById('vtx-theme').textContent = css;
            document.getElementById('vtx-content').innerHTML = html;
            """, ["css": themeCSS, "html": body])
    }

    /// The page itself stays put: links open in their own app (a browser for
    /// web links, the default app for files), except jumps within the page.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.navigationType == .linkActivated || action.navigationType == .formSubmitted,
              let url = action.request.url else {
            decisionHandler(action.navigationType == .other ? .allow : .cancel)
            return
        }
        if url.fragment != nil, url.withoutFragment == pageURL.withoutFragment {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        NSWorkspace.shared.open(url)
    }

    private static let baseCSS = """
    html { background: var(--bg); }
    body {
      margin: 0; padding: 4px var(--pad-x) 40px;
      color: var(--fg); background: var(--bg);
      font-family: -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
      line-height: 1.55; -webkit-font-smoothing: antialiased; word-wrap: break-word;
    }
    main { max-width: 860px; }
    a { color: var(--link); text-decoration: none; }
    a:hover { text-decoration: underline; }
    h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1.4em 0 0.6em; font-weight: 600; }
    h1 { font-size: 1.8em; padding-bottom: 0.3em; border-bottom: 1px solid var(--rule); }
    h2 { font-size: 1.4em; padding-bottom: 0.3em; border-bottom: 1px solid var(--rule); }
    h3 { font-size: 1.2em; } h4 { font-size: 1em; }
    h5, h6 { font-size: 0.9em; color: var(--muted); }
    main > :first-child { margin-top: 0.6em; }
    p, ul, ol, blockquote, pre, table, dl, .vtx-frontmatter { margin: 0 0 1em; }
    ul, ol { padding-left: 1.8em; }
    li + li { margin-top: 0.2em; }
    li > input[type=checkbox] { margin: 0 0.4em 0 -1.3em; vertical-align: middle; }
    ul:has(> li > input[type=checkbox]) { list-style: none; }
    blockquote { margin-left: 0; padding: 0 1em; color: var(--muted); border-left: 3px solid var(--rule); }
    hr { border: 0; height: 1px; background: var(--rule); margin: 1.5em 0; }
    code, pre, kbd { font-family: var(--mono); font-size: 0.88em; }
    code { background: var(--tint); padding: 0.15em 0.35em; border-radius: 4px; }
    pre { background: var(--tint); padding: 0.8em 1em; border-radius: 6px; overflow-x: auto; line-height: 1.4; }
    pre code { background: none; padding: 0; font-size: 1em; }
    table { border-collapse: collapse; display: block; overflow-x: auto; }
    th, td { border: 1px solid var(--rule); padding: 0.35em 0.75em; text-align: left; vertical-align: top; }
    th { font-weight: 600; background: var(--tint); }
    img { max-width: 100%; }
    .vtx-frontmatter { font-size: 0.9em; }
    .vtx-frontmatter th { white-space: nowrap; font-family: var(--mono); font-weight: 500; }
    .vtx-frontmatter td { white-space: pre-wrap; }
    .vtx-missing { color: var(--muted); font-style: italic; }
    .footnotes { font-size: 0.9em; color: var(--muted); }
    """
}

// MARK: - Rendering

enum MarkdownRenderer {
    private static let registered: Void = cmark_gfm_core_extensions_ensure_registered()

    /// Front matter as a table, then the Markdown as GitHub-flavored HTML.
    static func html(_ text: String) -> String {
        let (frontMatter, markdown) = splitFrontMatter(text)
        return (frontMatter.map(frontMatterTable) ?? "") + render(markdown)
    }

    private static func render(_ markdown: String) -> String {
        _ = registered
        // Raw HTML is passed through (READMEs use it for images and
        // <details>); the tagfilter extension drops <script>, <iframe> and
        // the like, and the page runs no scripts anyway.
        let options = CMARK_OPT_UNSAFE | CMARK_OPT_FOOTNOTES | CMARK_OPT_GITHUB_PRE_LANG
        guard let parser = cmark_parser_new(options) else { return "" }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "autolink", "tasklist", "tagfilter"] {
            if let ext = cmark_find_syntax_extension(name) {
                cmark_parser_attach_syntax_extension(parser, ext)
            }
        }
        markdown.utf8CString.withUnsafeBufferPointer { buf in
            cmark_parser_feed(parser, buf.baseAddress, buf.count - 1)
        }
        guard let doc = cmark_parser_finish(parser) else { return "" }
        defer { cmark_node_free(doc) }
        guard let out = cmark_render_html(doc, options, cmark_parser_get_syntax_extensions(parser)) else { return "" }
        defer { free(out) }
        return String(cString: out)
    }

    /// Splits off a leading `---` … `---` (or `...`) YAML block.
    static func splitFrontMatter(_ text: String) -> (String?, String) {
        var lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return (nil, text) }
        lines.removeFirst()
        guard let end = lines.firstIndex(where: {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return t == "---" || t == "..."
        }) else { return (nil, text) }
        let yaml = lines[..<end].joined(separator: "\n")
        let rest = lines[(end + 1)...].joined(separator: "\n")
        return (yaml, rest)
    }

    /// Top-level `key: value` lines become rows; indented or list lines
    /// that follow belong to the value above them.
    static func frontMatterTable(_ yaml: String) -> String {
        var rows: [(key: String, value: String)] = []
        for raw in yaml.components(separatedBy: "\n") {
            let line = raw.replacingOccurrences(of: "\r", with: "")
            if let first = line.first, first != " ", first != "\t", first != "-", first != "#",
               let colon = line.firstIndex(of: ":") {
                let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
                let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                rows.append((key, value))
            } else if !rows.isEmpty, !line.trimmingCharacters(in: .whitespaces).isEmpty {
                let piece = line.trimmingCharacters(in: .whitespaces)
                rows[rows.count - 1].value += rows[rows.count - 1].value.isEmpty ? piece : "\n" + piece
            }
        }
        guard !rows.isEmpty else { return "<pre class=\"vtx-frontmatter\"><code>\(escape(yaml))</code></pre>" }
        let body = rows.map { "<tr><th>\(escape($0.key))</th><td>\(escape(unquote($0.value)))</td></tr>" }
            .joined()
        return "<table class=\"vtx-frontmatter\"><tbody>\(body)</tbody></table>"
    }

    private static func unquote(_ s: String) -> String {
        for q in ["\"", "'"] where s.count >= 2 && s.hasPrefix(q) && s.hasSuffix(q) {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - Watching

/// Calls `onChange` on the main queue whenever the file at `path` changes,
/// including when an editor saves by writing a new file and renaming it over
/// the old one (vim's default): the watch then moves to the new file. While
/// the file doesn't exist it watches the folder instead, which changes when
/// the file is created, so nothing is polled.
final class FileWatcher {
    private let path: String
    private let onChange: () -> Void
    private var source: DispatchSourceFileSystemObject?
    /// The folder's watch, only while the file is missing.
    private var folderSource: DispatchSourceFileSystemObject?
    private var stopped = false

    init(path: String, onChange: @escaping () -> Void) {
        self.path = path
        self.onChange = onChange
        if !watch() { waitForFile() }
    }

    deinit { stop() }

    func stop() {
        stopped = true
        folderSource?.cancel()
        folderSource = nil
        source?.cancel()
        source = nil
    }

    @discardableResult
    private func watch() -> Bool {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return false }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .revoke, .attrib], queue: .main)
        src.setEventHandler { [weak self, weak src] in
            guard let self, let src, !self.stopped else { return }
            if !src.data.isDisjoint(with: [.delete, .rename, .revoke]) {
                // The name now points at a different file (or none).
                src.cancel()
                self.source = nil
                if !self.watch() { self.waitForFile() }
            }
            self.onChange()
        }
        src.setCancelHandler { close(fd) }
        source = src
        src.resume()
        return true
    }

    /// Watches the file's folder until the file shows up in it, then
    /// watches the file. Gives up quietly if the folder doesn't exist.
    private func waitForFile() {
        guard folderSource == nil, !stopped else { return }
        let fd = open((path as NSString).deletingLastPathComponent, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        src.setEventHandler { [weak self] in
            guard let self, !self.stopped, self.watch() else { return }
            self.folderSource?.cancel()
            self.folderSource = nil
            self.onChange()
        }
        src.setCancelHandler { close(fd) }
        folderSource = src
        src.resume()
    }
}

private extension URL {
    var withoutFragment: URL {
        var c = URLComponents(url: self, resolvingAgainstBaseURL: false)
        c?.fragment = nil
        return c?.url ?? self
    }
}

private extension NSColor {
    var luminance: CGFloat {
        let c = usingColorSpace(.sRGB) ?? self
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
    }

    func css(alpha: CGFloat) -> String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "rgba(%d, %d, %d, %.2f)", Int(c.redComponent * 255),
                      Int(c.greenComponent * 255), Int(c.blueComponent * 255), alpha)
    }
}
