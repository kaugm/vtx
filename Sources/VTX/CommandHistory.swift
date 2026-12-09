import Foundation

/// Commands run in vtx, with the directory they ran in and their exit status,
/// shared by all windows. Stored as JSON lines in Application Support.
///
/// Until vtx has history of its own, it also reads ~/.zsh_history (read only)
/// so suggestions work from the first day; those entries rank last.
///
/// Commands typed with a leading space are not recorded, like zsh's
/// HIST_IGNORE_SPACE (vtx's own Shell menu commands start with one).
final class CommandHistory {
    static let shared = CommandHistory()

    struct Entry: Codable {
        let c: String        // command line
        let d: String?       // directory, nil when imported
        let x: Int32?        // exit status, nil when imported
        let t: Double        // time, seconds since 1970
    }

    private static let maxEntries = 10_000
    private static let maxImported = 5_000

    /// Newest last. Main thread only.
    private var entries: [Entry] = []
    private var imported: [String] = []
    private var loaded = false
    private let io = DispatchQueue(label: "vtx.history")

    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("vtx/history.jsonl")
    }

    private init() {}

    // MARK: Recording

    func record(command: String, directory: String?, exitStatus: Int32) {
        guard Self.isSuggestable(command), !command.hasPrefix(" ") else { return }
        load()
        let e = Entry(c: command, d: directory, x: exitStatus, t: Date().timeIntervalSince1970)
        entries.append(e)
        let compact = entries.count > Self.maxEntries + 1000
        if compact { entries.removeFirst(entries.count - Self.maxEntries) }
        let snapshot = compact ? entries : nil
        io.async {
            if let snapshot { Self.rewrite(snapshot) } else { Self.append(e) }
        }
    }

    // MARK: Suggesting

    /// The best completion of `prefix`: a command that starts with it, ran
    /// successfully, preferring this directory, then anywhere, then the
    /// imported zsh history; newest first in each.
    func suggestion(for prefix: String, directory: String?) -> String? {
        guard !prefix.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        load()
        func fits(_ c: String) -> Bool { c.count > prefix.count && c.hasPrefix(prefix) }
        var anywhere: String?
        for e in entries.reversed() where e.x == 0 && fits(e.c) {
            if directory != nil && e.d == directory { return e.c }
            if anywhere == nil { anywhere = e.c }
        }
        if let anywhere { return anywhere }
        return imported.last(where: fits)
    }

    /// One line, no control characters: safe to type into the shell.
    static func isSuggestable(_ command: String) -> Bool {
        !command.trimmingCharacters(in: .whitespaces).isEmpty
            && !command.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    // MARK: Storage

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let data = try? Data(contentsOf: Self.fileURL) {
            let decoder = JSONDecoder()
            entries = data.split(separator: UInt8(ascii: "\n")).compactMap {
                try? decoder.decode(Entry.self, from: Data($0))
            }
            if entries.count > Self.maxEntries { entries.removeFirst(entries.count - Self.maxEntries) }
        }
        imported = Self.readZshHistory()
    }

    private static func append(_ e: Entry) {
        guard var line = try? JSONEncoder().encode(e) else { return }
        line.append(UInt8(ascii: "\n"))
        let url = fileURL
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: line)
    }

    private static func rewrite(_ all: [Entry]) {
        let encoder = JSONEncoder()
        var data = Data()
        for e in all {
            guard let line = try? encoder.encode(e) else { continue }
            data.append(line)
            data.append(UInt8(ascii: "\n"))
        }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    /// ~/.zsh_history, newest last, deduplicated. Handles the extended
    /// format (`: <time>:<duration>;command`), backslash-continued lines, and
    /// zsh's "metafied" bytes.
    private static func readZshHistory() -> [String] {
        let env = ProcessInfo.processInfo.environment
        let path = env["HISTFILE"] ?? (NSHomeDirectory() as NSString).appendingPathComponent(".zsh_history")
        guard let raw = FileManager.default.contents(atPath: path) else { return [] }

        var bytes = [UInt8]()
        bytes.reserveCapacity(raw.count)
        var meta = false
        for b in raw {
            if meta { bytes.append(b ^ 32); meta = false }
            else if b == 0x83 { meta = true }
            else { bytes.append(b) }
        }
        let text = String(decoding: bytes, as: UTF8.self)

        var commands: [String] = []
        var pending = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var l = Substring(line)
            if pending.isEmpty, l.hasPrefix(": "), let semi = l.firstIndex(of: ";") {
                l = l[l.index(after: semi)...]
            }
            if l.hasSuffix("\\") {
                pending += l.dropLast() + "\n"   // multi-line: dropped below
                continue
            }
            let command = pending + l
            pending = ""
            if isSuggestable(command) { commands.append(command) }
        }

        var seen = Set<String>()
        var out: [String] = []
        for c in commands.reversed() where seen.insert(c).inserted {
            out.append(c)
            if out.count == maxImported { break }
        }
        return out.reversed()
    }
}
