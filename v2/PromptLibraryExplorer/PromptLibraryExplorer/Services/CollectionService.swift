import Foundation

struct FileCollection: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var paths: [String]
    var createdAt: Date
    /// The collection set this collection lives in (nil = top level).
    var parentID: UUID?

    init(id: UUID = UUID(), name: String, paths: [String] = [], createdAt: Date = Date(), parentID: UUID? = nil) {
        self.id = id
        self.name = name
        self.paths = paths
        self.createdAt = createdAt
        self.parentID = parentID
    }
}

/// A folder in the collections sidebar. Holds collections and other sets; never files.
struct CollectionSet: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var createdAt: Date
    /// The enclosing set (nil = top level).
    var parentID: UUID?

    init(id: UUID = UUID(), name: String, createdAt: Date = Date(), parentID: UUID? = nil) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.parentID = parentID
    }
}

/// Shared helpers for small JSON stores in Application Support/PromptLibraryExplorer/.
enum CollectionServiceStorage {
    static var directoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent(AppIdentity.supportFolderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func load<T: Decodable>(_ type: T.Type, from fileName: String, in directory: URL? = nil) -> T? {
        let url = (directory ?? directoryURL).appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    /// Outcome of loading a JSON array store.
    enum LoadStatus: Equatable {
        /// No file yet: start empty.
        case missing
        /// Every element decoded.
        case loaded
        /// Some elements couldn't be decoded and were skipped; the original file was copied to `backup`.
        case partial(skipped: Int, backup: URL?)
        /// The file couldn't be read or isn't a JSON array. It was moved aside to `backup` so a later
        /// save can't overwrite the only copy.
        case unreadable(backup: URL?)

        /// True when the in-memory data is a faithful copy of the file (safe to repair and re-save).
        var isClean: Bool {
            switch self {
            case .missing, .loaded: return true
            case .partial, .unreadable: return false
            }
        }
    }

    /// Wraps an element so one undecodable entry doesn't fail the whole array.
    private struct Lenient<Element: Decodable>: Decodable {
        let value: Element?
        init(from decoder: Decoder) throws {
            value = try? Element(from: decoder)
        }
    }

    /// Loads a JSON array element by element: bad elements are skipped (and the file backed up),
    /// an unreadable file is renamed to `<name>.corrupt-<timestamp>.json` and an empty array returned.
    static func loadArray<Element: Decodable>(
        _ type: Element.Type,
        from fileName: String,
        in directory: URL? = nil
    ) -> (elements: [Element], status: LoadStatus) {
        let directory = directory ?? directoryURL
        let url = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return ([], .missing) }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url),
              let wrapped = try? decoder.decode([Lenient<Element>].self, from: data)
        else {
            let backup = backupURL(for: fileName, in: directory)
            do {
                try FileManager.default.moveItem(at: url, to: backup)
                NSLog("PromptLibraryExplorer: %@ couldn't be read; moved it to %@", fileName, backup.lastPathComponent)
                return ([], .unreadable(backup: backup))
            } catch {
                NSLog("PromptLibraryExplorer: %@ couldn't be read or backed up: %@", fileName, error.localizedDescription)
                return ([], .unreadable(backup: nil))
            }
        }

        let elements = wrapped.compactMap(\.value)
        let skipped = wrapped.count - elements.count
        guard skipped > 0 else { return (elements, .loaded) }

        let backup = backupURL(for: fileName, in: directory)
        let copied = (try? FileManager.default.copyItem(at: url, to: backup)) != nil
        NSLog("PromptLibraryExplorer: skipped %d unreadable entries in %@", skipped, fileName)
        return (elements, .partial(skipped: skipped, backup: copied ? backup : nil))
    }

    private static func backupURL(for fileName: String, in directoryURL: URL) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let base = (fileName as NSString).deletingPathExtension
        var candidate = directoryURL.appendingPathComponent("\(base).corrupt-\(stamp).json")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directoryURL.appendingPathComponent("\(base).corrupt-\(stamp)-\(counter).json")
            counter += 1
        }
        return candidate
    }

    static func save<T: Encodable>(_ value: T, to fileName: String, in directory: URL? = nil) {
        let url = (directory ?? directoryURL).appendingPathComponent(fileName)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: [.atomic])
    }

    /// Returns `path` rewritten when it equals `oldPath` or lives beneath it.
    static func migrated(_ path: String, from oldPath: String, to newPath: String) -> String? {
        if path == oldPath { return newPath }
        let prefix = oldPath.hasSuffix("/") ? oldPath : oldPath + "/"
        if path.hasPrefix(prefix) {
            let target = newPath.hasSuffix("/") ? newPath : newPath + "/"
            return target + path.dropFirst(prefix.count)
        }
        return nil
    }
}

@MainActor
final class CollectionService {
    static let shared = CollectionService()

    static let fileName = "collections.json"
    static let setsFileName = "collection-sets.json"
    private var collections: [FileCollection]
    private var sets: [CollectionSet]
    /// nil = Application Support/PromptLibraryExplorer (the app); tests inject a temp folder.
    private let directory: URL?

    init(directory: URL? = nil) {
        self.directory = directory
        let loadedCollections = CollectionServiceStorage.loadArray(FileCollection.self, from: Self.fileName, in: directory)
        let loadedSets = CollectionServiceStorage.loadArray(CollectionSet.self, from: Self.setsFileName, in: directory)
        collections = loadedCollections.elements
        sets = loadedSets.elements

        // Only repair (and re-save) when both files loaded faithfully. If either was unreadable or
        // partly skipped, "orphaned" parents may just be entries we couldn't decode; leave the data
        // as-is so nothing is written until the user makes a change (the backup stays either way).
        guard loadedCollections.status.isClean, loadedSets.status.isClean else { return }

        // A set deleted by an older build (or a hand-edited file) must not strand its children.
        let setIDs = Set(sets.map(\.id))
        var repaired = false
        for index in collections.indices {
            if let parent = collections[index].parentID, !setIDs.contains(parent) {
                collections[index].parentID = nil
                repaired = true
            }
        }
        for index in sets.indices {
            if let parent = sets[index].parentID, !setIDs.contains(parent) || parent == sets[index].id {
                sets[index].parentID = nil
                repaired = true
            }
        }
        if repaired {
            persist()
            persistSets()
        }
    }

    func all() -> [FileCollection] { collections }

    func allSets() -> [CollectionSet] { sets }

    func collection(id: UUID) -> FileCollection? {
        collections.first { $0.id == id }
    }

    @discardableResult
    func create(name: String, paths: [String], parentID: UUID? = nil) -> FileCollection {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let collection = FileCollection(
            name: trimmed.isEmpty ? "Untitled Collection" : trimmed,
            paths: Self.uniqued(paths),
            parentID: parentID.flatMap { id in sets.contains { $0.id == id } ? id : nil }
        )
        collections.append(collection)
        persist()
        return collection
    }

    func rename(id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        mutate(id) { $0.name = trimmed }
    }

    func delete(id: UUID) {
        let before = collections.count
        collections.removeAll { $0.id == id }
        if collections.count != before { persist() }
    }

    /// Moves a collection into `setID` (nil = top level).
    func move(collection id: UUID, toSet setID: UUID?) {
        if let setID, !sets.contains(where: { $0.id == setID }) { return }
        mutate(id) { $0.parentID = setID }
    }

    // MARK: Sets

    @discardableResult
    func createSet(name: String, parentID: UUID? = nil) -> CollectionSet {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let set = CollectionSet(
            name: trimmed.isEmpty ? "Untitled Set" : trimmed,
            parentID: parentID.flatMap { id in sets.contains { $0.id == id } ? id : nil }
        )
        sets.append(set)
        persistSets()
        return set
    }

    func renameSet(id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = sets.firstIndex(where: { $0.id == id }),
              sets[index].name != trimmed else { return }
        sets[index].name = trimmed
        persistSets()
    }

    /// Deletes a set. Its collections and sub-sets move up to the set's parent,
    /// so no collection is ever lost by deleting a set.
    func deleteSet(id: UUID) {
        guard let index = sets.firstIndex(where: { $0.id == id }) else { return }
        let parent = sets[index].parentID
        sets.remove(at: index)
        for i in sets.indices where sets[i].parentID == id {
            sets[i].parentID = parent
        }
        var collectionsChanged = false
        for i in collections.indices where collections[i].parentID == id {
            collections[i].parentID = parent
            collectionsChanged = true
        }
        persistSets()
        if collectionsChanged { persist() }
    }

    /// Moves a set under `parentID` (nil = top level). Refuses moves that would
    /// put a set inside itself or one of its descendants.
    func moveSet(id: UUID, toParent parentID: UUID?) {
        guard let index = sets.firstIndex(where: { $0.id == id }) else { return }
        if let parentID {
            guard sets.contains(where: { $0.id == parentID }),
                  !descendantSetIDs(of: id, including: true).contains(parentID) else { return }
        }
        guard sets[index].parentID != parentID else { return }
        sets[index].parentID = parentID
        persistSets()
    }

    /// `id`'s sub-sets at every depth (plus `id` itself when `including`).
    func descendantSetIDs(of id: UUID, including: Bool = false) -> Set<UUID> {
        var result: Set<UUID> = including ? [id] : []
        var frontier = [id]
        while let current = frontier.popLast() {
            for child in sets where child.parentID == current && result.insert(child.id).inserted {
                frontier.append(child.id)
            }
        }
        return result
    }

    /// Replaces every collection and set (curation import / restore / sync).
    /// Parent links to sets that don't exist are cleared so nothing is stranded.
    func replaceAll(collections newCollections: [FileCollection], sets newSets: [CollectionSet]) {
        let setIDs = Set(newSets.map(\.id))
        var cleanedSets = newSets
        for index in cleanedSets.indices {
            if let parent = cleanedSets[index].parentID, !setIDs.contains(parent) || parent == cleanedSets[index].id {
                cleanedSets[index].parentID = nil
            }
        }
        var cleanedCollections = newCollections
        for index in cleanedCollections.indices {
            if let parent = cleanedCollections[index].parentID, !setIDs.contains(parent) {
                cleanedCollections[index].parentID = nil
            }
            cleanedCollections[index].paths = Self.uniqued(cleanedCollections[index].paths)
        }
        if cleanedSets != sets {
            sets = cleanedSets
            persistSets()
        }
        if cleanedCollections != collections {
            collections = cleanedCollections
            persist()
        }
    }

    // MARK: Membership

    func add(paths: [String], to id: UUID) {
        mutate(id) { collection in
            var seen = Set(collection.paths)
            for path in paths where seen.insert(path).inserted {
                collection.paths.append(path)
            }
        }
    }

    func remove(paths: [String], from id: UUID) {
        let removing = Set(paths)
        mutate(id) { $0.paths.removeAll { removing.contains($0) } }
    }

    /// Replaces the order of a collection's paths. Paths not already in the collection are ignored;
    /// existing paths omitted from `paths` are kept at the end in their previous order.
    func reorder(id: UUID, paths: [String]) {
        mutate(id) { collection in
            let existing = Set(collection.paths)
            var ordered = Self.uniqued(paths.filter { existing.contains($0) })
            let placed = Set(ordered)
            ordered.append(contentsOf: collection.paths.filter { !placed.contains($0) })
            collection.paths = ordered
        }
    }

    func migratePaths(from oldPath: String, to newPath: String) {
        guard oldPath != newPath else { return }
        var changed = false
        for index in collections.indices {
            var updated: [String] = []
            var seen = Set<String>()
            for path in collections[index].paths {
                let mapped = CollectionServiceStorage.migrated(path, from: oldPath, to: newPath) ?? path
                if mapped != path { changed = true }
                if seen.insert(mapped).inserted { updated.append(mapped) }
            }
            collections[index].paths = updated
        }
        if changed { persist() }
    }

    func removePaths(_ paths: [String]) {
        let removing = Set(paths)
        guard !removing.isEmpty else { return }
        var changed = false
        for index in collections.indices {
            let before = collections[index].paths.count
            collections[index].paths.removeAll { removing.contains($0) }
            if collections[index].paths.count != before { changed = true }
        }
        if changed { persist() }
    }

    // MARK: - Private

    private func mutate(_ id: UUID, _ body: (inout FileCollection) -> Void) {
        guard let index = collections.firstIndex(where: { $0.id == id }) else { return }
        let before = collections[index]
        body(&collections[index])
        if collections[index] != before { persist() }
    }

    private func persist() {
        CollectionServiceStorage.save(collections, to: Self.fileName, in: directory)
        CurationStoreEvents.post(.collections)
    }

    private func persistSets() {
        CollectionServiceStorage.save(sets, to: Self.setsFileName, in: directory)
        CurationStoreEvents.post(.collectionSets)
    }

    private static func uniqued(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }
}
