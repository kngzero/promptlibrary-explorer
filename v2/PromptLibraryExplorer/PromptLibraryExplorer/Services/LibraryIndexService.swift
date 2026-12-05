import Foundation
import ImageIO
import SQLite3

// MARK: - Public value types

struct LibrarySearchHit: Sendable, Hashable, Identifiable {
    var id: String { path }
    let path: String
    let fileName: String
    let folderPath: String
    /// Prompt excerpt with the match; plain text, matched terms wrapped in «».
    let snippet: String
    /// bm25 rank (lower is better).
    let rank: Double
}

struct GenerationParameters: Sendable, Hashable {
    var model: String?
    var sampler: String?
    var seed: String?
    var steps: String?
    var cfg: String?
    var width: Int?
    var height: Int?

    init(
        model: String? = nil,
        sampler: String? = nil,
        seed: String? = nil,
        steps: String? = nil,
        cfg: String? = nil,
        width: Int? = nil,
        height: Int? = nil
    ) {
        self.model = model
        self.sampler = sampler
        self.seed = seed
        self.steps = steps
        self.cfg = cfg
        self.width = width
        self.height = height
    }

    /// Builds parameters from display fields (A1111 parameter blocks, ComfyUI extraction, etc.).
    init(fields: [PromptMetadataField]) {
        self.init()
        for field in fields {
            let key = Self.canonical(field.label)
            let value = field.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            switch key {
            case "model", "modelname", "sdmodel", "checkpoint", "ckptname", "unetname":
                if model == nil { model = value }
            case "sampler", "samplername":
                if sampler == nil { sampler = value }
            case "seed", "noiseseed":
                if seed == nil { seed = value }
            case "steps":
                if steps == nil { steps = value }
            case "cfgscale", "cfg", "guidancescale":
                if cfg == nil { cfg = value }
            case "size":
                if width == nil || height == nil, let (w, h) = Self.sizeFromString(value) {
                    width = w
                    height = h
                }
            case "width":
                if width == nil { width = Int(value) }
            case "height":
                if height == nil { height = Int(value) }
            default:
                break
            }
        }
    }

    fileprivate var hasAnyValue: Bool {
        model != nil || sampler != nil || seed != nil || steps != nil || cfg != nil || width != nil || height != nil
    }

    fileprivate static func sizeFromString(_ value: String) -> (Int, Int)? {
        let parts = value.lowercased()
            .replacingOccurrences(of: "×", with: "x")
            .split(separator: "x")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]), w > 0, h > 0 else { return nil }
        return (w, h)
    }

    private static func canonical(_ value: String) -> String {
        String(value.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}

struct LibraryIndexStats: Sendable {
    let fileCount: Int
    let lastIndexed: Date?
}

// MARK: - Service

/// Persistent full-text index of prompts across a library, backed by SQLite FTS5.
/// All work happens on this actor, never on the main thread.
actor LibraryIndexService {
    static let shared = LibraryIndexService()

    private var db: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]
    private var didAttemptOpen = false
    private let databaseURL: URL

    /// `indexLibrary` suspends while extracting a batch, and `movePath` /
    /// `removeEntries` can run on this actor meanwhile (reentrancy). Paths they
    /// touch while any build is in flight are logged here, and a build drops
    /// extracted records at or under them instead of resurrecting ghost rows.
    private var activeBuildCount = 0
    private var pathsMutatedDuringBuilds: [String] = []
    /// Only the app's own index (`shared`, default location) feeds Spotlight;
    /// test instances on a temp database never post `didChangeNotification`.
    private let postsChanges: Bool

    init(databaseURL: URL? = nil) {
        postsChanges = databaseURL == nil
        if let databaseURL {
            self.databaseURL = databaseURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.databaseURL = base
                .appendingPathComponent(AppIdentity.supportFolderName, isDirectory: true)
                .appendingPathComponent("library-index.sqlite")
        }
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        if let db { sqlite3_close_v2(db) }
    }

    // MARK: Indexing

    func indexLibrary(root: URL, progress: (@Sendable (_ done: Int, _ total: Int) -> Void)?) async {
        guard openIfNeeded() else { return }
        let rootPath = Self.normalizedPath(root.path)

        activeBuildCount += 1
        let mutationLogStart = pathsMutatedDuringBuilds.count
        defer {
            activeBuildCount -= 1
            if activeBuildCount == 0 { pathsMutatedDuringBuilds.removeAll() }
        }

        let candidates = Self.walk(rootPath: rootPath)
        guard !Task.isCancelled, let candidates else { return }

        let existing = existingSignatures(under: rootPath)
        var toIndex: [LibraryIndexCandidate] = []
        var seen = Set<String>()
        seen.reserveCapacity(candidates.count)
        for candidate in candidates {
            seen.insert(candidate.path)
            if let signature = existing[candidate.path],
               abs(signature.mtime - candidate.mtime) < 0.0005,
               signature.size == candidate.size
            {
                continue
            }
            toIndex.append(candidate)
        }

        // Remove rows for files that disappeared.
        let stale = existing.keys.filter { !seen.contains($0) }
        if !stale.isEmpty {
            transaction {
                for path in stale { deleteRow(path: path) }
            }
            postChange(removed: stale)
        }

        let total = toIndex.count
        progress?(0, total)

        var done = 0
        let batchSize = 200
        var start = 0
        while start < total {
            if Task.isCancelled { return }
            let batch = Array(toIndex[start..<min(start + batchSize, total)])
            var records = await Self.extractRecords(batch)
            if Task.isCancelled { return }
            // Files moved, renamed or removed while this batch was being read
            // are stale; the mutation already fixed their rows (the next index
            // picks up anything new).
            let mutated = pathsMutatedDuringBuilds[mutationLogStart...]
            if !mutated.isEmpty {
                records.removeAll { record in
                    mutated.contains { Self.isSameOrDescendant(record.path, of: $0) }
                }
            }
            transaction {
                for record in records { upsert(record) }
            }
            postChange(upserted: records.map(\.path))
            done += batch.count
            start += batchSize
            progress?(done, total)
        }

        guard !Task.isCancelled else { return }
        exec("INSERT OR REPLACE INTO roots(root, last_indexed) VALUES(?, ?)", [.text(rootPath), .double(Date().timeIntervalSince1970)])
    }

    // MARK: Queries

    func search(_ query: String, under root: URL?, limit: Int = 200) async -> [LibrarySearchHit] {
        guard openIfNeeded(), let match = Self.ftsQuery(from: query) else { return [] }
        var sql = """
        SELECT f.path, f.name, f.folder,
               snippet(prompts, 2, '«', '»', '…', 24),
               bm25(prompts, \(Self.bm25Weights)),
               snippet(prompts, 1, '«', '»', '…', 24),
               snippet(prompts, 3, '«', '»', '…', 24)
        FROM prompts JOIN files f ON f.id = prompts.rowid
        WHERE prompts MATCH ?
        """
        var bindings: [SQLValue] = [.text(match)]
        if let root {
            let (lower, upper) = Self.descendantRange(Self.normalizedPath(root.path))
            sql += " AND f.path > ? AND f.path < ?"
            bindings += [.text(lower), .text(upper)]
        }
        sql += " ORDER BY bm25(prompts, \(Self.bm25Weights)) LIMIT ?"
        bindings.append(.int(Int64(max(1, limit))))

        var hits: [LibrarySearchHit] = []
        self.query(sql, bindings) { stmt in
            hits.append(LibrarySearchHit(
                path: Self.columnText(stmt, 0) ?? "",
                fileName: Self.columnText(stmt, 1) ?? "",
                folderPath: Self.columnText(stmt, 2) ?? "",
                snippet: Self.bestSnippet(
                    prompt: Self.columnText(stmt, 3),
                    name: Self.columnText(stmt, 5),
                    negative: Self.columnText(stmt, 6)
                ),
                rank: sqlite3_column_double(stmt, 4)
            ))
        }
        return hits
    }

    func parameters(forPaths paths: [String]) async -> [String: GenerationParameters] {
        guard openIfNeeded(), !paths.isEmpty else { return [:] }
        var result: [String: GenerationParameters] = [:]
        let chunkSize = 400
        var index = 0
        while index < paths.count {
            let chunk = Array(paths[index..<min(index + chunkSize, paths.count)])
            index += chunkSize
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let sql = "SELECT path, model, sampler, seed, steps, cfg, width, height FROM files WHERE path IN (\(placeholders))"
            // Not cached: the placeholder count varies.
            queryUncached(sql, chunk.map { .text($0) }) { stmt in
                let params = GenerationParameters(
                    model: Self.columnText(stmt, 1),
                    sampler: Self.columnText(stmt, 2),
                    seed: Self.columnText(stmt, 3),
                    steps: Self.columnText(stmt, 4),
                    cfg: Self.columnText(stmt, 5),
                    width: Self.columnInt(stmt, 6),
                    height: Self.columnInt(stmt, 7)
                )
                if params.hasAnyValue, let path = Self.columnText(stmt, 0) {
                    result[path] = params
                }
            }
        }
        return result
    }

    /// Prompt Statistics rows: every indexed file under `root` (nil = all), or
    /// exactly `paths` when given, with its prompt text and parameters.
    /// Ratings and flags are filled in by the caller.
    func statsRows(under root: URL?, paths: [String]? = nil) async -> [PromptStatsRow] {
        guard openIfNeeded() else { return [] }
        let select = """
        SELECT f.path, f.mtime, f.model, f.sampler, f.steps, f.cfg, p.prompt
        FROM files f LEFT JOIN prompts p ON p.rowid = f.id
        """
        var rows: [PromptStatsRow] = []
        func read(_ stmt: OpaquePointer) {
            let mtime = sqlite3_column_double(stmt, 1)
            rows.append(PromptStatsRow(
                path: Self.columnText(stmt, 0) ?? "",
                date: mtime > 0 ? Date(timeIntervalSince1970: mtime) : nil,
                prompt: Self.columnText(stmt, 6) ?? "",
                model: Self.columnText(stmt, 2),
                sampler: Self.columnText(stmt, 3),
                steps: Self.columnText(stmt, 4),
                cfg: Self.columnText(stmt, 5)
            ))
        }
        if let paths {
            var index = 0
            while index < paths.count {
                if Task.isCancelled { return rows }
                let chunk = Array(paths[index..<min(index + 400, paths.count)])
                index += 400
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                queryUncached(select + " WHERE f.path IN (\(placeholders))", chunk.map { .text($0) }, row: read)
            }
        } else if let root {
            let (lower, upper) = Self.descendantRange(Self.normalizedPath(root.path))
            queryUncached(select + " WHERE f.path > ? AND f.path < ?", [.text(lower), .text(upper)], row: read)
        } else {
            queryUncached(select, [], row: read)
        }
        return rows
    }

    func movePath(from oldPath: String, to newPath: String) async {
        guard openIfNeeded() else { return }
        let old = Self.normalizedPath(oldPath)
        let new = Self.normalizedPath(newPath)
        guard old != new else { return }
        noteMutation(old)
        noteMutation(new)
        let offset = Int64(old.unicodeScalars.count + 1)
        let (lower, upper) = Self.descendantRange(old)
        let newURL = URL(fileURLWithPath: new)
        let newName = newURL.lastPathComponent
        let newFolder = newURL.deletingLastPathComponent().path
        let movedPaths = postsChanges ? indexedPaths(atOrUnder: old) : []

        transaction {
            // Anything already at the destination is replaced.
            deleteRow(path: new)
            let (newLower, newUpper) = Self.descendantRange(new)
            deleteRange(lower: newLower, upper: newUpper)

            exec("UPDATE files SET path = ?, folder = ?, name = ? WHERE path = ?",
                 [.text(new), .text(newFolder), .text(newName), .text(old)])
            exec("UPDATE prompts SET path = ?, name = ? WHERE rowid = (SELECT id FROM files WHERE path = ?)",
                 [.text(new), .text(newName), .text(new)])

            exec("""
                 UPDATE files SET path = ? || substr(path, ?), folder = ? || substr(folder, ?)
                 WHERE path > ? AND path < ?
                 """,
                 [.text(new), .int(offset), .text(new), .int(offset), .text(lower), .text(upper)])
            let (movedLower, movedUpper) = Self.descendantRange(new)
            exec("""
                 UPDATE prompts SET path = (SELECT path FROM files WHERE files.id = prompts.rowid)
                 WHERE rowid IN (SELECT id FROM files WHERE path > ? AND path < ?)
                 """,
                 [.text(movedLower), .text(movedUpper)])
            exec("UPDATE roots SET root = ? WHERE root = ?", [.text(new), .text(old)])
        }
        if !movedPaths.isEmpty {
            let oldPrefixCount = old.count
            postChange(
                upserted: movedPaths.map { new + String($0.dropFirst(oldPrefixCount)) },
                removed: movedPaths
            )
        }
    }

    func removeEntries(under path: String) async {
        guard openIfNeeded() else { return }
        let normalized = Self.normalizedPath(path)
        noteMutation(normalized)
        let removedPaths = postsChanges ? indexedPaths(atOrUnder: normalized) : []
        let (lower, upper) = Self.descendantRange(normalized)
        transaction {
            deleteRow(path: normalized)
            deleteRange(lower: lower, upper: upper)
        }
        postChange(removed: removedPaths)
    }

    /// Per-path update for live folder changes and ingest: each path that is a new
    /// or changed (mtime + size) indexable file is re-extracted; paths that no longer
    /// exist lose their rows (and descendants). Unchanged files are skipped.
    func index(paths: [String]) async {
        guard openIfNeeded(), !paths.isEmpty else { return }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey, .creationDateKey]
        var candidates: [LibraryIndexCandidate] = []
        var missing: [String] = []
        for raw in Set(paths) {
            let path = Self.normalizedPath(raw)
            let url = URL(fileURLWithPath: path)
            let name = url.lastPathComponent
            guard FileManager.default.fileExists(atPath: path) else {
                missing.append(path)
                continue
            }
            guard Self.isIndexable(name),
                  let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true
            else { continue }
            let mtime = values.contentModificationDate?.timeIntervalSince1970 ?? 0
            let size = Int64(values.fileSize ?? 0)
            var unchanged = false
            query("SELECT mtime, size FROM files WHERE path = ?", [.text(path)]) { stmt in
                unchanged = abs(sqlite3_column_double(stmt, 0) - mtime) < 0.0005 && sqlite3_column_int64(stmt, 1) == size
            }
            if unchanged { continue }
            candidates.append(LibraryIndexCandidate(
                path: path, name: name, folder: url.deletingLastPathComponent().path, mtime: mtime, size: size,
                ctime: values.creationDate?.timeIntervalSince1970
            ))
        }
        if !missing.isEmpty {
            for path in missing { noteMutation(path) }
            let removedPaths = postsChanges ? missing.flatMap { indexedPaths(atOrUnder: $0) } : []
            defer { postChange(removed: removedPaths) }
            transaction {
                for path in missing {
                    deleteRow(path: path)
                    let (lower, upper) = Self.descendantRange(path)
                    deleteRange(lower: lower, upper: upper)
                }
            }
        }
        guard !candidates.isEmpty else { return }
        let records = await Self.extractRecords(candidates)
        transaction {
            // A file removed while it was being read must not come back as a ghost row.
            for record in records where FileManager.default.fileExists(atPath: record.path) { upsert(record) }
        }
        postChange(upserted: records.map(\.path).filter { FileManager.default.fileExists(atPath: $0) })
    }

    /// Re-reads files that are already indexed even though they didn't change: their
    /// recognised image text (ImageTextService) did. Paths not in the index are skipped;
    /// the next index picks them up.
    func refreshIndexedText(paths: [String]) async {
        guard openIfNeeded(), !paths.isEmpty else { return }
        var candidates: [LibraryIndexCandidate] = []
        for raw in Set(paths) {
            let path = Self.normalizedPath(raw)
            query("SELECT folder, name, mtime, size FROM files WHERE path = ?", [.text(path)]) { stmt in
                candidates.append(LibraryIndexCandidate(
                    path: path,
                    name: Self.columnText(stmt, 1) ?? (path as NSString).lastPathComponent,
                    folder: Self.columnText(stmt, 0) ?? (path as NSString).deletingLastPathComponent,
                    mtime: sqlite3_column_double(stmt, 2),
                    size: sqlite3_column_int64(stmt, 3)
                ))
            }
        }
        guard !candidates.isEmpty else { return }
        let records = await Self.extractRecords(candidates)
        transaction {
            for record in records where FileManager.default.fileExists(atPath: record.path) { upsert(record) }
        }
    }

    private func noteMutation(_ path: String) {
        guard activeBuildCount > 0 else { return }
        pathsMutatedDuringBuilds.append(path)
    }

    private static func isSameOrDescendant(_ path: String, of ancestor: String) -> Bool {
        if path == ancestor { return true }
        if ancestor == "/" { return path.hasPrefix("/") }
        return path.hasPrefix(ancestor + "/")
    }

    func stats(under root: URL?) async -> LibraryIndexStats {
        guard openIfNeeded() else { return LibraryIndexStats(fileCount: 0, lastIndexed: nil) }
        var count = 0
        var last: Double?
        if let root {
            let rootPath = Self.normalizedPath(root.path)
            let (lower, upper) = Self.descendantRange(rootPath)
            query("SELECT COUNT(*) FROM files WHERE path > ? AND path < ?", [.text(lower), .text(upper)]) { stmt in
                count = Int(sqlite3_column_int64(stmt, 0))
            }
            // The most recent index of this root or any ancestor root covers it.
            query("SELECT root, last_indexed FROM roots", []) { stmt in
                guard let indexedRoot = Self.columnText(stmt, 0) else { return }
                if rootPath == indexedRoot || rootPath.hasPrefix(indexedRoot == "/" ? "/" : indexedRoot + "/") {
                    let value = sqlite3_column_double(stmt, 1)
                    last = max(last ?? 0, value)
                }
            }
        } else {
            query("SELECT COUNT(*) FROM files", []) { stmt in
                count = Int(sqlite3_column_int64(stmt, 0))
            }
            query("SELECT MAX(last_indexed) FROM roots", []) { stmt in
                if sqlite3_column_type(stmt, 0) != SQLITE_NULL {
                    last = sqlite3_column_double(stmt, 0)
                }
            }
        }
        return LibraryIndexStats(fileCount: count, lastIndexed: last.map { Date(timeIntervalSince1970: $0) })
    }

    func reset() async {
        guard openIfNeeded() else { return }
        transaction {
            exec("DELETE FROM files", [])
            exec("DELETE FROM prompts", [])
            exec("DELETE FROM roots", [])
        }
        exec("VACUUM", [])
        postChange(reset: true)
    }

    // MARK: - Change feed (Spotlight)

    /// Posted by `shared` after rows change. userInfo: `upsertedPathsKey` / `removedPathsKey`
    /// ([String]) and `resetKey` (Bool). Posted from the actor; observers hop to the main actor.
    nonisolated static let didChangeNotification = Notification.Name("LibraryIndexService.didChange")
    nonisolated static let upsertedPathsKey = "upserted"
    nonisolated static let removedPathsKey = "removed"
    nonisolated static let resetKey = "reset"

    private func postChange(upserted: [String] = [], removed: [String] = [], reset: Bool = false) {
        guard postsChanges, reset || !upserted.isEmpty || !removed.isEmpty else { return }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil, userInfo: [
            Self.upsertedPathsKey: upserted, Self.removedPathsKey: removed, Self.resetKey: reset,
        ])
    }

    /// Indexed file paths equal to or under `path`.
    private func indexedPaths(atOrUnder path: String) -> [String] {
        var paths: [String] = []
        let (lower, upper) = Self.descendantRange(path)
        queryUncached("SELECT path FROM files WHERE path = ? OR (path > ? AND path < ?)",
                      [.text(path), .text(lower), .text(upper)]) { stmt in
            if let value = Self.columnText(stmt, 0) { paths.append(value) }
        }
        return paths
    }

    /// Spotlight source rows: exactly `paths` when given, else every file under `root`
    /// (nil = the whole index).
    func spotlightRows(forPaths paths: [String]? = nil, under root: URL? = nil) async -> [LibraryIndexSpotlightRow] {
        guard openIfNeeded() else { return [] }
        let select = "SELECT f.path, f.name, f.folder, p.prompt, p.negative, f.model, f.sampler, f.width, f.height "
            + "FROM files f LEFT JOIN prompts p ON p.rowid = f.id"
        var rows: [LibraryIndexSpotlightRow] = []
        func read(_ stmt: OpaquePointer) {
            guard let path = Self.columnText(stmt, 0) else { return }
            rows.append(LibraryIndexSpotlightRow(
                path: path,
                name: Self.columnText(stmt, 1) ?? (path as NSString).lastPathComponent,
                folder: Self.columnText(stmt, 2) ?? (path as NSString).deletingLastPathComponent,
                prompt: Self.columnText(stmt, 3) ?? "",
                negative: Self.columnText(stmt, 4) ?? "",
                model: Self.columnText(stmt, 5),
                sampler: Self.columnText(stmt, 6),
                width: Self.columnInt(stmt, 7),
                height: Self.columnInt(stmt, 8)
            ))
        }
        if let paths {
            var index = 0
            while index < paths.count {
                if Task.isCancelled { return rows }
                let chunk = Array(paths[index..<min(index + 400, paths.count)])
                index += 400
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                queryUncached(select + " WHERE f.path IN (\(placeholders))", chunk.map { .text($0) }, row: read)
            }
        } else if let root {
            let (lower, upper) = Self.descendantRange(Self.normalizedPath(root.path))
            queryUncached(select + " WHERE f.path > ? AND f.path < ?", [.text(lower), .text(upper)], row: read)
        } else {
            queryUncached(select, [], row: read)
        }
        return rows
    }

    /// Every root that has been indexed (Spotlight domains).
    func indexedRoots() async -> [String] {
        guard openIfNeeded() else { return [] }
        var roots: [String] = []
        queryUncached("SELECT root FROM roots", []) { stmt in
            if let root = Self.columnText(stmt, 0) { roots.append(root) }
        }
        return roots
    }

    // MARK: - Capture dates & GPS (Timeline, Map, Sort by Capture Date)

    private static let captureSelect = """
        SELECT id, path, mtime, ctime, capture_date, capture_origin, capture_offset,
               latitude, longitude, altitude, geo_version, name, folder, size
        FROM files
        """

    private static func captureRow(_ stmt: OpaquePointer) -> CaptureIndexRow? {
        guard let path = columnText(stmt, 1) else { return nil }
        var capture = CaptureMetadata()
        if sqlite3_column_type(stmt, 4) != SQLITE_NULL {
            capture.captureDate = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
            capture.origin = columnInt(stmt, 5).flatMap(CaptureDateOrigin.init(rawValue:))
            capture.utcOffset = columnInt(stmt, 6)
        }
        if sqlite3_column_type(stmt, 7) != SQLITE_NULL, sqlite3_column_type(stmt, 8) != SQLITE_NULL {
            let coordinate = GeoCoordinate(
                latitude: sqlite3_column_double(stmt, 7),
                longitude: sqlite3_column_double(stmt, 8),
                altitude: sqlite3_column_type(stmt, 9) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 9)
            )
            capture.coordinate = coordinate.isPlausible ? coordinate : nil
        }
        let mtime = sqlite3_column_double(stmt, 2)
        return CaptureIndexRow(
            path: path,
            mtime: mtime > 0 ? Date(timeIntervalSince1970: mtime) : nil,
            ctime: sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)),
            capture: capture,
            isExtracted: (columnInt(stmt, 10) ?? 0) >= GeoMetadataExtractor.version
        )
    }

    /// Capture rows for exactly `paths` (those in the index).
    func captureRows(forPaths paths: [String]) async -> [String: CaptureIndexRow] {
        guard openIfNeeded(), !paths.isEmpty else { return [:] }
        var result: [String: CaptureIndexRow] = [:]
        var index = 0
        while index < paths.count {
            if Task.isCancelled { return result }
            let chunk = Array(paths[index..<min(index + 400, paths.count)])
            index += 400
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            queryUncached(Self.captureSelect + " WHERE path IN (\(placeholders))", chunk.map { .text($0) }) { stmt in
                if let row = Self.captureRow(stmt) { result[row.path] = row }
            }
        }
        return result
    }

    /// Capture rows for every indexed file under `root` (nil = the whole index),
    /// in one pass: the Timeline and Map read a whole library from this.
    func captureRows(under root: URL?) async -> [CaptureIndexRow] {
        guard openIfNeeded() else { return [] }
        var rows: [CaptureIndexRow] = []
        if let root {
            let (lower, upper) = Self.descendantRange(Self.normalizedPath(root.path))
            queryUncached(Self.captureSelect + " WHERE path > ? AND path < ?", [.text(lower), .text(upper)]) { stmt in
                if let row = Self.captureRow(stmt) { rows.append(row) }
            }
        } else {
            queryUncached(Self.captureSelect, []) { stmt in
                if let row = Self.captureRow(stmt) { rows.append(row) }
            }
        }
        return rows
    }

    /// Stores capture data read outside indexing (the timeline reading a folder
    /// that isn't indexed yet, the backfill). Only rows whose mtime still
    /// matches are touched, so a file that changed meanwhile is re-read by the
    /// next index instead.
    func storeCapture(_ updates: [CaptureIndexUpdate]) async {
        guard openIfNeeded(), !updates.isEmpty else { return }
        func opt(_ d: Double?) -> SQLValue { d.map { .double($0) } ?? .null }
        func opt(_ i: Int?) -> SQLValue { i.map { .int(Int64($0)) } ?? .null }
        transaction {
            for update in updates {
                let c = update.capture
                exec("""
                     UPDATE files SET ctime = COALESCE(?, ctime), capture_date = ?, capture_origin = ?, capture_offset = ?,
                            latitude = ?, longitude = ?, altitude = ?, geo_version = ?
                     WHERE path = ? AND abs(mtime - ?) < 0.0005
                     """,
                     [opt(update.ctime), opt(c.captureDate?.timeIntervalSince1970), opt(c.origin?.rawValue), opt(c.utcOffset),
                      opt(c.coordinate?.latitude), opt(c.coordinate?.longitude), opt(c.coordinate?.altitude),
                      .int(Int64(GeoMetadataExtractor.version)), .text(update.path), .double(update.mtime)])
            }
        }
    }

    /// Rows under `root` whose capture data hasn't been read (older index rows),
    /// excluding online-only files (mtime -1), `id` ascending after `afterID`.
    func captureBackfillCandidates(under root: URL?, afterID: Int64, limit: Int) async -> [(id: Int64, candidate: LibraryIndexCandidate)] {
        guard openIfNeeded() else { return [] }
        var sql = "SELECT id, path, name, folder, mtime, size, ctime FROM files WHERE geo_version < ? AND mtime >= 0 AND id > ?"
        var bindings: [SQLValue] = [.int(Int64(GeoMetadataExtractor.version)), .int(afterID)]
        if let root {
            let (lower, upper) = Self.descendantRange(Self.normalizedPath(root.path))
            sql += " AND path > ? AND path < ?"
            bindings += [.text(lower), .text(upper)]
        }
        sql += " ORDER BY id LIMIT ?"
        bindings.append(.int(Int64(max(1, limit))))
        var result: [(id: Int64, candidate: LibraryIndexCandidate)] = []
        queryUncached(sql, bindings) { stmt in
            guard let path = Self.columnText(stmt, 1) else { return }
            result.append((sqlite3_column_int64(stmt, 0), LibraryIndexCandidate(
                path: path,
                name: Self.columnText(stmt, 2) ?? (path as NSString).lastPathComponent,
                folder: Self.columnText(stmt, 3) ?? (path as NSString).deletingLastPathComponent,
                mtime: sqlite3_column_double(stmt, 4),
                size: sqlite3_column_int64(stmt, 5),
                ctime: sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 6)
            )))
        }
        return result
    }

    /// How many rows under `root` still need their capture data read.
    func captureBackfillPendingCount(under root: URL?) async -> Int {
        guard openIfNeeded() else { return 0 }
        var count = 0
        var sql = "SELECT COUNT(*) FROM files WHERE geo_version < ? AND mtime >= 0"
        var bindings: [SQLValue] = [.int(Int64(GeoMetadataExtractor.version))]
        if let root {
            let (lower, upper) = Self.descendantRange(Self.normalizedPath(root.path))
            sql += " AND path > ? AND path < ?"
            bindings += [.text(lower), .text(upper)]
        }
        queryUncached(sql, bindings) { stmt in count = Int(sqlite3_column_int64(stmt, 0)) }
        return count
    }

    /// Reads capture dates / GPS for index rows that predate them, in small
    /// batches, until none are left or the task is cancelled. Returns how many
    /// rows were updated. Online-only files are skipped (never downloaded).
    @discardableResult
    func backfillCaptureMetadata(
        under root: URL?,
        batchSize: Int = 48,
        progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil
    ) async -> Int {
        let total = await captureBackfillPendingCount(under: root)
        guard total > 0 else { return 0 }
        var afterID: Int64 = 0
        var done = 0
        progress?(0, total)
        while !Task.isCancelled {
            let batch = await captureBackfillCandidates(under: root, afterID: afterID, limit: batchSize)
            guard let last = batch.last else { break }
            afterID = last.id
            let updates = await Self.readCaptureUpdates(batch.map(\.candidate))
            if Task.isCancelled { break }
            await storeCapture(updates)
            done += batch.count
            progress?(min(done, total), total)
            // Stay out of the way of browsing.
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return done
    }

    /// Capture data for `candidates`, read in parallel off the actor.
    static func readCaptureUpdates(_ candidates: [LibraryIndexCandidate]) async -> [CaptureIndexUpdate] {
        await withTaskGroup(of: CaptureIndexUpdate?.self) { group in
            let width = max(2, min(6, ProcessInfo.processInfo.activeProcessorCount / 2))
            var next = 0
            var results: [CaptureIndexUpdate] = []
            func enqueue() {
                guard next < candidates.count else { return }
                let candidate = candidates[next]
                next += 1
                group.addTask(priority: .utility) {
                    let url = URL(fileURLWithPath: candidate.path)
                    guard CloudFileStatus.isLocallyAvailable(path: candidate.path) else { return nil }
                    let ctime = candidate.ctime
                        ?? (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate?.timeIntervalSince1970
                    let capture = await GeoMetadataExtractor.read(url: url)
                    return CaptureIndexUpdate(path: candidate.path, mtime: candidate.mtime, ctime: ctime, capture: capture)
                }
            }
            for _ in 0..<width { enqueue() }
            while let result = await group.next() {
                if let result { results.append(result) }
                if Task.isCancelled { group.cancelAll(); break }
                enqueue()
            }
            return results
        }
    }

    // MARK: - Database plumbing

    enum SQLValue {
        case text(String)
        case int(Int64)
        case double(Double)
        case null
    }

    private func openIfNeeded() -> Bool {
        if db != nil { return true }
        if didAttemptOpen { return false }
        didAttemptOpen = true

        try? FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(databaseURL.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close_v2(handle) }
            return false
        }
        db = handle
        sqlite3_busy_timeout(handle, 3000)

        let schema = """
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        PRAGMA temp_store = MEMORY;
        CREATE TABLE IF NOT EXISTS files(
            id INTEGER PRIMARY KEY,
            path TEXT NOT NULL UNIQUE,
            folder TEXT,
            name TEXT,
            mtime REAL,
            size INTEGER,
            model TEXT,
            sampler TEXT,
            seed TEXT,
            steps TEXT,
            cfg TEXT,
            width INTEGER,
            height INTEGER
        );
        CREATE INDEX IF NOT EXISTS files_folder ON files(folder);
        CREATE VIRTUAL TABLE IF NOT EXISTS prompts USING fts5(
            path UNINDEXED, name, prompt, negative,
            tokenize = 'unicode61 remove_diacritics 2'
        );
        CREATE TABLE IF NOT EXISTS roots(root TEXT PRIMARY KEY, last_indexed REAL);
        """
        if sqlite3_exec(handle, schema, nil, nil, nil) != SQLITE_OK {
            sqlite3_close_v2(handle)
            db = nil
            return false
        }
        migratePromptsTableIfNeeded(handle)
        migrateCaptureColumnsIfNeeded(handle)
        return true
    }

    /// Search needs `negative` as an indexed FTS column. A database whose
    /// `prompts` table lacks it (or has it UNINDEXED) is rebuilt: the FTS table is
    /// recreated and the file rows cleared so the next index re-extracts every file.
    private func migratePromptsTableIfNeeded(_ handle: OpaquePointer) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'prompts'", -1, &stmt, nil) == SQLITE_OK,
              let stmt
        else { return }
        var definition = ""
        if sqlite3_step(stmt) == SQLITE_ROW, let text = sqlite3_column_text(stmt, 0) {
            definition = String(cString: text).lowercased()
        }
        sqlite3_finalize(stmt)
        guard !definition.isEmpty else { return }
        let compact = definition.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let hasIndexedNegative = compact.contains("negative") && !compact.contains("negative unindexed")
        guard !hasIndexedNegative else { return }

        let rebuild = """
        BEGIN IMMEDIATE;
        DROP TABLE IF EXISTS prompts;
        CREATE VIRTUAL TABLE prompts USING fts5(
            path UNINDEXED, name, prompt, negative,
            tokenize = 'unicode61 remove_diacritics 2'
        );
        DELETE FROM files;
        DELETE FROM roots;
        COMMIT;
        """
        if sqlite3_exec(handle, rebuild, nil, nil, nil) != SQLITE_OK {
            sqlite3_exec(handle, "ROLLBACK", nil, nil, nil)
        }
    }

    /// Capture date + GPS columns (Timeline, Map, Sort by Capture Date). Added in
    /// place with ALTER TABLE ADD COLUMN, so existing rows (and their prompts)
    /// keep everything; their `geo_version` is 0 until the backfill reads them.
    static let captureColumns: [(name: String, definition: String)] = [
        ("ctime", "REAL"),
        ("capture_date", "REAL"),
        ("capture_origin", "INTEGER"),
        ("capture_offset", "INTEGER"),
        ("latitude", "REAL"),
        ("longitude", "REAL"),
        ("altitude", "REAL"),
        ("geo_version", "INTEGER NOT NULL DEFAULT 0"),
    ]

    private func migrateCaptureColumnsIfNeeded(_ handle: OpaquePointer) {
        var existing = Set<String>()
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(handle, "PRAGMA table_info(files)", -1, &stmt, nil) == SQLITE_OK, let stmt {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let name = sqlite3_column_text(stmt, 1) { existing.insert(String(cString: name).lowercased()) }
            }
            sqlite3_finalize(stmt)
        }
        guard !existing.isEmpty else { return }
        for column in Self.captureColumns where !existing.contains(column.name) {
            sqlite3_exec(handle, "ALTER TABLE files ADD COLUMN \(column.name) \(column.definition)", nil, nil, nil)
        }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func statement(_ sql: String) -> OpaquePointer? {
        if let cached = statements[sql] {
            sqlite3_reset(cached)
            sqlite3_clear_bindings(cached)
            return cached
        }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        statements[sql] = stmt
        return stmt
    }

    private static func bind(_ values: [SQLValue], to stmt: OpaquePointer) {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .text(let string): sqlite3_bind_text(stmt, index, string, -1, transient)
            case .int(let int): sqlite3_bind_int64(stmt, index, int)
            case .double(let double): sqlite3_bind_double(stmt, index, double)
            case .null: sqlite3_bind_null(stmt, index)
            }
        }
    }

    @discardableResult
    private func exec(_ sql: String, _ values: [SQLValue]) -> Bool {
        guard let stmt = statement(sql) else { return false }
        Self.bind(values, to: stmt)
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW { rc = sqlite3_step(stmt) }
        sqlite3_reset(stmt)
        return rc == SQLITE_DONE
    }

    private func query(_ sql: String, _ values: [SQLValue], row: (OpaquePointer) -> Void) {
        guard let stmt = statement(sql) else { return }
        Self.bind(values, to: stmt)
        while sqlite3_step(stmt) == SQLITE_ROW { row(stmt) }
        sqlite3_reset(stmt)
    }

    private func queryUncached(_ sql: String, _ values: [SQLValue], row: (OpaquePointer) -> Void) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        Self.bind(values, to: stmt)
        while sqlite3_step(stmt) == SQLITE_ROW { row(stmt) }
    }

    private func transaction(_ body: () -> Void) {
        sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil)
        body()
        if sqlite3_exec(db, "COMMIT", nil, nil, nil) != SQLITE_OK {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
        }
    }

    private func deleteRow(path: String) {
        exec("DELETE FROM prompts WHERE rowid = (SELECT id FROM files WHERE path = ?)", [.text(path)])
        exec("DELETE FROM files WHERE path = ?", [.text(path)])
    }

    private func deleteRange(lower: String, upper: String) {
        exec("DELETE FROM prompts WHERE rowid IN (SELECT id FROM files WHERE path > ? AND path < ?)", [.text(lower), .text(upper)])
        exec("DELETE FROM files WHERE path > ? AND path < ?", [.text(lower), .text(upper)])
    }

    private func existingSignatures(under rootPath: String) -> [String: (mtime: Double, size: Int64)] {
        var result: [String: (mtime: Double, size: Int64)] = [:]
        let (lower, upper) = Self.descendantRange(rootPath)
        query("SELECT path, mtime, size FROM files WHERE path > ? AND path < ?", [.text(lower), .text(upper)]) { stmt in
            if let path = Self.columnText(stmt, 0) {
                result[path] = (sqlite3_column_double(stmt, 1), sqlite3_column_int64(stmt, 2))
            }
        }
        return result
    }

    private func upsert(_ record: LibraryIndexRecord) {
        func opt(_ s: String?) -> SQLValue { s.map { .text($0) } ?? .null }
        func opt(_ i: Int?) -> SQLValue { i.map { .int(Int64($0)) } ?? .null }
        func opt(_ d: Double?) -> SQLValue { d.map { .double($0) } ?? .null }
        let p = record.parameters
        let c = record.capture
        exec("""
             INSERT INTO files(path, folder, name, mtime, size, model, sampler, seed, steps, cfg, width, height,
                               ctime, capture_date, capture_origin, capture_offset, latitude, longitude, altitude, geo_version)
             VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
             ON CONFLICT(path) DO UPDATE SET
                folder = excluded.folder, name = excluded.name, mtime = excluded.mtime, size = excluded.size,
                model = excluded.model, sampler = excluded.sampler, seed = excluded.seed, steps = excluded.steps,
                cfg = excluded.cfg, width = excluded.width, height = excluded.height,
                ctime = excluded.ctime, capture_date = excluded.capture_date, capture_origin = excluded.capture_origin,
                capture_offset = excluded.capture_offset, latitude = excluded.latitude, longitude = excluded.longitude,
                altitude = excluded.altitude, geo_version = excluded.geo_version
             """,
             [.text(record.path), .text(record.folder), .text(record.name), .double(record.mtime), .int(record.size),
              opt(p.model), opt(p.sampler), opt(p.seed), opt(p.steps), opt(p.cfg), opt(p.width), opt(p.height),
              opt(record.ctime), opt(c.captureDate?.timeIntervalSince1970), opt(c.origin?.rawValue), opt(c.utcOffset),
              opt(c.coordinate?.latitude), opt(c.coordinate?.longitude), opt(c.coordinate?.altitude),
              .int(Int64(record.captureVersion))])
        var rowID: Int64?
        query("SELECT id FROM files WHERE path = ?", [.text(record.path)]) { stmt in
            rowID = sqlite3_column_int64(stmt, 0)
        }
        guard let rowID else { return }
        exec("DELETE FROM prompts WHERE rowid = ?", [.int(rowID)])
        exec("INSERT INTO prompts(rowid, path, name, prompt, negative) VALUES(?, ?, ?, ?, ?)",
             [.int(rowID), .text(record.path), .text(Self.searchableNameColumn(for: record)),
              .text(record.prompt), .text(record.negative)])
    }

    // MARK: - Static helpers

    private static func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL, let cString = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: cString)
    }

    private static func columnInt(_ stmt: OpaquePointer, _ index: Int32) -> Int? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        return Int(sqlite3_column_int64(stmt, index))
    }

    /// Trims trailing slashes only. Deliberately not `standardizingPath`, which can drop a
    /// `/private` prefix and so stop matching the paths the browser uses.
    static func normalizedPath(_ path: String) -> String {
        var result = path
        while result.count > 1 && result.hasSuffix("/") { result.removeLast() }
        return result
    }

    /// Exclusive bounds matching every path strictly beneath `path` ("/" sorts right before "0").
    static func descendantRange(_ path: String) -> (String, String) {
        if path == "/" { return ("/", "0") }
        return (path + "/", path + "0")
    }

    /// The FTS `name` column: the searchable file name, plus a document title (Mood /
    /// Story) so titles get the name column's weight.
    static func searchableNameColumn(for record: LibraryIndexRecord) -> String {
        let name = searchableName(record.name)
        let title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? name : name + "\n" + title
    }

    /// Filenames like "portrait_of-a_cat.png" become searchable words.
    private static func searchableName(_ name: String) -> String {
        name.replacingOccurrences(of: "_", with: " ")
    }

    /// Column weights for bm25 (path, name, prompt, negative): names weigh most,
    /// negative prompts least, so a negative-only match ranks below prompt matches.
    static let bm25Weights = "0.0, 2.0, 1.0, 0.3"

    /// The prompt excerpt; the negative-prompt excerpt when only that matched;
    /// the file name when there is no prompt at all.
    private static func bestSnippet(prompt: String?, name: String?, negative: String? = nil) -> String {
        let promptSnippet = cleanSnippet(prompt ?? "")
        if promptSnippet.contains("«") { return promptSnippet }
        let negativeSnippet = cleanSnippet(negative ?? "")
        if negativeSnippet.contains("«") { return "Negative: " + negativeSnippet }
        if !promptSnippet.isEmpty { return promptSnippet }
        return cleanSnippet(name ?? "")
    }

    private static func cleanSnippet(_ snippet: String) -> String {
        snippet
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Translates the user query syntax into a safe FTS5 MATCH expression.
    /// Words are ANDed, `"quoted phrase"` stays a phrase, `-word` excludes, `word*` is a prefix.
    /// Terms match the file name, prompt and (weighted lower) negative prompt; `neg:word`
    /// matches only the negative prompt. `-word` excludes on name/prompt only (so
    /// `-blurry` doesn't drop every file with "blurry" in its negative prompt);
    /// `-neg:word` excludes on the negative prompt.
    /// Every term is quoted so FTS5 operators/punctuation in user text are inert.
    /// Returns nil when the query has no positive term.
    static func ftsQuery(from query: String) -> String? {
        var positives: [String] = []
        var negativePromptPositives: [String] = []
        var exclusions: [String] = []

        let chars = Array(query)
        var i = 0
        while i < chars.count {
            if chars[i].isWhitespace { i += 1; continue }
            var negate = false
            if chars[i] == "-" {
                negate = true
                i += 1
                if i >= chars.count { break }
                if chars[i].isWhitespace { continue }
            }
            var negativeColumn = false
            if i + 4 <= chars.count, String(chars[i..<(i + 4)]).lowercased() == "neg:" {
                negativeColumn = true
                i += 4
                if i >= chars.count { break }
                if chars[i].isWhitespace { continue }
            }
            var term = ""
            var isPhrase = false
            if chars[i] == "\"" {
                isPhrase = true
                i += 1
                while i < chars.count, chars[i] != "\"" { term.append(chars[i]); i += 1 }
                i += 1 // closing quote (or end)
            } else {
                while i < chars.count, !chars[i].isWhitespace { term.append(chars[i]); i += 1 }
            }
            var prefix = false
            if !isPhrase, term.hasSuffix("*") {
                prefix = true
                while term.hasSuffix("*") { term.removeLast() }
            } else if isPhrase, i < chars.count, chars[i] == "*" {
                prefix = true
                i += 1
            }
            guard term.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) else { continue }
            let quoted = "\"" + term.replacingOccurrences(of: "\"", with: "\"\"") + "\"" + (prefix ? "*" : "")
            switch (negate, negativeColumn) {
            case (false, false): positives.append(quoted)
            case (false, true): negativePromptPositives.append(quoted)
            case (true, false): exclusions.append("{name prompt} : " + quoted)
            case (true, true): exclusions.append("negative : " + quoted)
            }
        }

        var parts: [String] = []
        if !positives.isEmpty {
            parts.append("{name prompt negative} : (" + positives.joined(separator: " AND ") + ")")
        }
        if !negativePromptPositives.isEmpty {
            parts.append("negative : (" + negativePromptPositives.joined(separator: " AND ") + ")")
        }
        guard !parts.isEmpty else { return nil }
        var expression = parts.count == 1 ? parts[0] : parts.map { "(" + $0 + ")" }.joined(separator: " AND ")
        for exclusion in exclusions {
            expression = "(" + expression + ") NOT (" + exclusion + ")"
        }
        return expression
    }

    /// Recursive walk of supported files (hidden files and package contents skipped). Paths are
    /// built from `rootPath` + child names so every row keeps the caller's root prefix
    /// (FileManager can resolve e.g. /var → /private/var). Returns nil when cancelled.
    private static func walk(rootPath: String) -> [LibraryIndexCandidate]? {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
                                      .contentModificationDateKey, .fileSizeKey, .creationDateKey]
        var result: [LibraryIndexCandidate] = []
        var stack = [rootPath]
        var visitedDirectories = 0
        while let directoryPath = stack.popLast() {
            let directory = URL(fileURLWithPath: directoryPath, isDirectory: true)
            visitedDirectories += 1
            if visitedDirectories % 64 == 0, Task.isCancelled { return nil }
            guard let children = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants]
            ) else { continue }
            for url in children {
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                if values.isDirectory == true {
                    if values.isPackage != true, values.isSymbolicLink != true {
                        stack.append(childPath(directoryPath, url.lastPathComponent))
                    }
                    continue
                }
                let name = url.lastPathComponent
                guard values.isRegularFile == true, isIndexable(name) else { continue }
                let path = childPath(directoryPath, name)
                result.append(LibraryIndexCandidate(
                    path: path,
                    name: name,
                    folder: directoryPath,
                    mtime: values.contentModificationDate?.timeIntervalSince1970 ?? 0,
                    size: Int64(values.fileSize ?? 0),
                    ctime: values.creationDate?.timeIntervalSince1970
                ))
            }
        }
        return result
    }

    private static func childPath(_ directory: String, _ name: String) -> String {
        directory == "/" ? "/" + name : directory + "/" + name
    }

    static func isIndexable(_ name: String) -> Bool {
        FileHelpers.isPlibFile(name)
            || FileHelpers.isAoeFile(name)
            || FileHelpers.isArtOfficialDocumentFile(name)
            || FileHelpers.isImageFile(name)
            || FileHelpers.isVideoFile(name)
            || FileHelpers.isAudioFile(name)
    }

    private static func extractRecords(_ batch: [LibraryIndexCandidate]) async -> [LibraryIndexRecord] {
        await withTaskGroup(of: (Int, LibraryIndexRecord).self) { group in
            let width = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))
            var next = 0
            var results = [LibraryIndexRecord?](repeating: nil, count: batch.count)
            func enqueue() {
                guard next < batch.count else { return }
                let index = next
                let candidate = batch[index]
                next += 1
                group.addTask { (index, await LibraryIndexExtractor.record(for: candidate)) }
            }
            for _ in 0..<width { enqueue() }
            while let (index, record) = await group.next() {
                results[index] = record
                if Task.isCancelled { group.cancelAll(); break }
                enqueue()
            }
            return results.compactMap { $0 }
        }
    }
}

// MARK: - Extraction

struct LibraryIndexCandidate: Sendable {
    let path: String
    let name: String
    let folder: String
    let mtime: Double
    let size: Int64
    /// File creation date (seconds since 1970), when the walk read it.
    var ctime: Double? = nil
}

struct LibraryIndexRecord: Sendable {
    let path: String
    let name: String
    let folder: String
    let mtime: Double
    let size: Int64
    var prompt: String = ""
    var negative: String = ""
    /// Document title (Mood / Story); indexed with the file name.
    var title: String = ""
    var parameters = GenerationParameters()
    /// File creation date (seconds since 1970).
    var ctime: Double? = nil
    /// Embedded capture date and GPS (GeoMetadata.swift).
    var capture = CaptureMetadata()
    /// `GeoMetadataExtractor.version` once `capture` was read; 0 = not read
    /// (online-only file), so the backfill looks again.
    var captureVersion = 0
}

/// Reads the same metadata the app shows for a file, without decoding images or touching the
/// parsers' in-memory caches (which are sized for browsing, not whole-library scans).
enum LibraryIndexExtractor {
    /// Text recognised in an image (ImageTextService), appended to its searchable prompt
    /// text. Installed by the app at launch; nil (tests) = no lookup.
    nonisolated(unsafe) static var imageTextLookup: (@Sendable (String) async -> String?)?

    static func record(for candidate: LibraryIndexCandidate) async -> LibraryIndexRecord {
        // Online-only cloud file: index the name only, never download it. The -1
        // mtime makes the next pass look at it again (once it's been downloaded).
        let url = URL(fileURLWithPath: candidate.path)
        let ctime = candidate.ctime
            ?? (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate?.timeIntervalSince1970
        guard CloudFileStatus.isLocallyAvailable(path: candidate.path) else {
            return LibraryIndexRecord(
                path: candidate.path, name: candidate.name, folder: candidate.folder, mtime: -1, size: candidate.size,
                ctime: ctime
            )
        }
        var record = LibraryIndexRecord(
            path: candidate.path,
            name: candidate.name,
            folder: candidate.folder,
            mtime: candidate.mtime,
            size: candidate.size,
            ctime: ctime
        )
        // Capture date and GPS (Timeline, Map, Sort by Capture Date): read for
        // every local file, so the backfill skips it.
        record.captureVersion = GeoMetadataExtractor.version
        let name = candidate.name

        if FileHelpers.isPlibFile(name) {
            if let data = try? Data(contentsOf: url),
               let file = try? JSONDecoder().decode(PlibFile.self, from: data)
            {
                let prompt = file.prompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let blind = file.blindPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let hint = file.hint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                record.prompt = [prompt.isEmpty ? blind : prompt, prompt.isEmpty ? "" : blind, hint]
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                if let model = file.generationInfo?.model, model != "N/A", !model.isEmpty {
                    record.parameters.model = model
                }
            }
        } else if FileHelpers.isAoeFile(name) {
            if let data = try? Data(contentsOf: url),
               let file = try? JSONDecoder().decode(AoeFile.self, from: data)
            {
                let full = file.analysis?.fullPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let hint = file.hint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let short = file.analysis?.shortDescription?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                record.prompt = [full, hint, short].filter { !$0.isEmpty }.joined(separator: "\n")
                if let model = file.model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
                    record.parameters.model = model
                }
            }
        } else if FileHelpers.isArtOfficialDocumentFile(name) {
            // Uncached read: whole-library scans must not churn the browsing cache.
            if let document = ArtOfficialDocument.read(from: url) {
                apply(document, to: &record)
            }
        } else if FileHelpers.isImageFile(name) {
            let meta = ImageMetadataParser.readMetadataUncached(at: url)
            record.prompt = meta.prompt
            record.negative = meta.negativePrompt ?? ""
            var params = GenerationParameters(fields: meta.fields)
            if let model = meta.model, !model.isEmpty { params.model = model }
            if params.width == nil || params.height == nil,
               let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
               let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            {
                params.width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
                params.height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
            }
            record.parameters = params
            record.capture = GeoMetadataExtractor.imageMetadata(at: url, fields: meta.fields)
            if let lookup = imageTextLookup, let text = await lookup(candidate.path), !text.isEmpty {
                record.prompt = record.prompt.isEmpty ? text : record.prompt + "\n" + text
            }
        } else if FileHelpers.isAudioFile(name) {
            let meta = await AudioMetadataParser.shared.parse(at: url)
            record.prompt = meta.searchText
        } else if FileHelpers.isVideoFile(name) {
            record.capture = await GeoMetadataExtractor.videoMetadata(at: url)
        }
        return record
    }

    /// Mood / Story search text: the title goes into the name column (weighted) and,
    /// with the body (names, notes, descriptions, script text, palette hex), into `prompt`.
    static func apply(_ document: ArtOfficialDocument, to record: inout LibraryIndexRecord) {
        let text = document.searchText
        record.title = text.title.trimmingCharacters(in: .whitespacesAndNewlines)
        record.prompt = document.indexText
    }
}

/// One indexed file's dates and location (Timeline, Map, sorting).
struct CaptureIndexRow: Sendable, Equatable {
    let path: String
    /// nil for online-only files (indexed with mtime -1).
    let mtime: Date?
    let ctime: Date?
    let capture: CaptureMetadata
    /// The capture data has been read (false: an older row the backfill hasn't reached).
    let isExtracted: Bool

    var resolved: ResolvedCaptureDate? {
        CaptureDateResolver.resolve(capture: capture, created: ctime, modified: mtime)
    }
}

/// Capture data read outside indexing, for `LibraryIndexService.storeCapture`.
struct CaptureIndexUpdate: Sendable {
    let path: String
    /// The row's mtime when it was read (the update only applies if it still matches).
    let mtime: Double
    let ctime: Double?
    let capture: CaptureMetadata
}

/// One file's searchable data for Core Spotlight (`SpotlightItemBuilder`).
struct LibraryIndexSpotlightRow: Sendable, Equatable {
    var path: String
    var name: String
    var folder: String
    var prompt: String
    var negative: String
    var model: String?
    var sampler: String?
    var width: Int?
    var height: Int?
}
