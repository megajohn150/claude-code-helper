import Foundation

/// Incremental index over ~/.claude/projects, persisted so restarts only read what is new.
public actor TranscriptStore {
    private struct Cache: Codable {
        var version: Int
        var files: [String: FileData]
        var descriptions: [String: String]
    }
    private static let version = 3
    private let root: URL
    private let cacheURL: URL?
    private var files: [String: FileData] = [:]
    private var descriptions: [String: String] = [:]
    private let configURL: URL?
    private let desktopURL: URL?
    private var desktop = DesktopConnectors()
    private var installed = Installed()
    private var unsaved = false
    private var lastSave = Date.distantPast

    public init(root: URL, cacheURL: URL?, configURL: URL? = nil, desktopURL: URL? = nil) {
        (self.configURL, self.desktopURL) = (configURL, desktopURL)
        self.root = root
        self.cacheURL = cacheURL
        if let cacheURL, let raw = try? Data(contentsOf: cacheURL),
           let cache = try? JSONDecoder().decode(Cache.self, from: raw), cache.version == Self.version {
            (files, descriptions) = (cache.files, cache.descriptions)
        }
    }

    /// Returns a new snapshot, or nil when nothing changed since the last call.
    /// Walks the folder and compares file sizes; the app calls it when `FolderWatcher` reports a change and on a slow poll.
    /// `progress(done, total)` is called now and then while files are read, for a first run that takes a while.
    public func refresh(force: Bool = false, progress: (@Sendable (Int, Int) -> Void)? = nil) -> Snapshot? {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        var changed = false
        // First find what needs reading, so the progress has a total.
        var todo: [(url: URL, size: UInt64, modified: Date)] = []
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys)
        while let url = walker?.nextObject() as? URL {
            guard url.pathExtension == "jsonl", let v = try? url.resourceValues(forKeys: Set(keys)),
                  let size = v.fileSize.map(UInt64.init), let modified = v.contentModificationDate else { continue }
            let data = files[url.path] ?? FileData()
            let complete = data.context != nil && data.calls != nil
            if data.size == size && data.modified == modified && complete { continue }
            todo.append((url, size, modified))
        }
        for (index, item) in todo.enumerated() {
            if index % 10 == 0 { progress?(index, todo.count) }
            let (url, size, modified) = item
            var data = files[url.path] ?? FileData()
            let complete = data.context != nil && data.calls != nil
            // Rewritten, or indexed before context sizes or tool calls were collected: read again from the start.
            if size < data.offset || !complete { data = FileData() }
            do { try TranscriptParser.read(url, into: &data) } catch { continue }
            (data.size, data.modified) = (size, modified)
            descriptions.merge(data.descriptions) { _, new in new }
            data.descriptions = [:]
            files[url.path] = data
            changed = true
        }
        if !todo.isEmpty { progress?(todo.count, todo.count) }
        // Deleted transcripts stay in the cache on purpose: Claude Code prunes old ones and the cost history should survive.
        unsaved = unsaved || changed
        // Rewriting megabytes every poll would wear the SSD; a crash only means re-reading the gap.
        if unsaved && Date().timeIntervalSince(lastSave) > 300 { save() }
        var fresh = configURL.map(Installed.init(config:)) ?? Installed()
        // What Claude Code showed the model wins over the SKILL.md header.
        fresh.descriptions.merge(descriptions) { _, listed in listed }
        if let desktopURL { fresh.connectors = desktop.read(desktopURL) }
        if fresh != installed { (installed, changed) = (fresh, true) }
        return changed || force ? Snapshot(files: files, installed: installed) : nil
    }

    /// Reads every transcript still on disk, so it runs only when asked for. Outside the actor so refreshing goes on.
    public nonisolated func search(_ query: String) async -> [String: String] {
        var found: [String: String] = [:]
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        while let url = walker?.nextObject() as? URL, !Task.isCancelled {
            guard url.pathExtension == "jsonl", let hit = TranscriptParser.search(url, for: query) else { continue }
            if found[hit.session] == nil { found[hit.session] = hit.snippet }
        }
        return found
    }

    public func save() {
        guard unsaved, let cacheURL else { return }
        do {
            try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(Cache(version: Self.version, files: files, descriptions: descriptions)).write(to: cacheURL, options: .atomic)
            // Holds prompt previews, so keep it private to this user.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cacheURL.path)
            (unsaved, lastSave) = (false, Date())
        } catch {
            NSLog("ClaudeCodeHelper: could not save cache: \(error)")
        }
    }
}
