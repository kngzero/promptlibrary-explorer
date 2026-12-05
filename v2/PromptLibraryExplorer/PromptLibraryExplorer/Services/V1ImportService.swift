import Foundation

/// Settings ▸ Art Official ▸ Beta ▸ Import: copies Explorer v1's curation
/// (collections and sets, ratings, flags, tags, favourites, smart folders,
/// snippets, stacks and edit recipes) into this beta, once, on request.
///
/// v1 is never written to. Its preferences are read as a dictionary and put in
/// a scratch defaults domain, and its JSON stores are copied to a temp folder;
/// the curation stores are built on those copies (the store loaders may move a
/// file they can't read, so they never see v1's own files). The copies become
/// a curation bundle, merged into the beta through the same path as
/// Settings ▸ Data ▸ Import, which takes a backup first so Undo Import works.
/// App preferences (layout, sort, appearance) are not brought across.
@MainActor
enum V1ImportService {
    /// v1's bundle id: its UserDefaults domain.
    nonisolated static let v1DefaultsDomain = "com.artofficial.promptlibrary-explorer"
    /// v1's Application Support folder name.
    nonisolated static let v1SupportFolderName = "PromptLibraryExplorer"
    /// When the last import ran (shown under the button).
    static let lastImportKey = "beta.v1Import.lastImport"

    private static let scratchDomain = "com.artofficial.promptlibrary-explorer.beta.v1-import"

    struct Summary: Equatable {
        var counts: CurationCounts
        var message: String
    }

    enum ImportError: LocalizedError {
        case nothingFound
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .nothingFound: return "Explorer v1's library wasn't found on this Mac, so there's nothing to bring in."
            case let .failed(detail): return "The import didn't finish: \(detail)"
            }
        }
    }

    nonisolated static var v1SupportDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(v1SupportFolderName, isDirectory: true)
    }

    /// Whether there is anything of v1's to import.
    static var isV1Available: Bool {
        let hasDefaults = !(UserDefaults.standard.persistentDomain(forName: v1DefaultsDomain) ?? [:]).isEmpty
        let hasFiles = v1SupportDirectory.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        return hasDefaults || hasFiles
    }

    static var lastImport: Date? {
        UserDefaults.standard.object(forKey: lastImportKey) as? Date
    }

    /// Builds the bundle from copies of v1's data. Nothing is imported yet.
    static func makeV1Bundle(
        v1Defaults: [String: Any]? = UserDefaults.standard.persistentDomain(forName: v1DefaultsDomain),
        v1Directory: URL? = v1SupportDirectory,
        fileManager: FileManager = .default
    ) throws -> CurationBundle {
        let domain = v1Defaults ?? [:]
        let hasFiles = v1Directory.map { fileManager.fileExists(atPath: $0.path) } ?? false
        guard !domain.isEmpty || hasFiles else { throw ImportError.nothingFound }

        // 1. Preferences → scratch domain.
        guard let scratch = UserDefaults(suiteName: scratchDomain) else { throw ImportError.failed("scratch preferences unavailable") }
        scratch.removePersistentDomain(forName: scratchDomain)
        scratch.setPersistentDomain(domain, forName: scratchDomain)
        defer { scratch.removePersistentDomain(forName: scratchDomain) }

        // 2. JSON stores → temp folder (top level only: the indexes and backups stay).
        let temp = fileManager.temporaryDirectory.appendingPathComponent("explorer-v1-import-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: temp) }
        if let v1Directory, let files = try? fileManager.contentsOfDirectory(at: v1Directory, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension.lowercased() == "json" {
                try? fileManager.copyItem(at: file, to: temp.appendingPathComponent(file.lastPathComponent))
            }
        }

        // 3. Stores on the copies → bundle.
        let stores = CurationStores.isolated(defaults: scratch, directory: temp)
        return CurationBundleBuilder.make(from: stores, roots: [], reason: "Explorer v1 import", deviceID: "explorer-v1-import")
    }

    /// Merges v1's curation into the beta's (v1's value wins where both have one).
    @discardableResult
    static func importFromV1(controller: CurationController? = nil) throws -> Summary {
        let controller = controller ?? .shared
        let bundle = try makeV1Bundle()
        do {
            try controller.importBundle(bundle, mode: .merge, includeSettings: false, sourceName: "Explorer v1")
        } catch {
            throw ImportError.failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
        UserDefaults.standard.set(Date(), forKey: lastImportKey)
        let counts = bundle.counts
        return Summary(counts: counts, message: message(for: counts))
    }

    nonisolated static func message(for counts: CurationCounts) -> String {
        var parts: [String] = []
        func add(_ n: Int, _ one: String, _ many: String) { if n > 0 { parts.append("\(n.formatted()) \(n == 1 ? one : many)") } }
        add(counts.collections, "collection", "collections")
        add(counts.ratings, "rating", "ratings")
        add(counts.tags, "tag", "tags")
        add(counts.flags, "flag", "flags")
        add(counts.favorites, "favorite", "favorites")
        add(counts.smartFolders, "smart folder", "smart folders")
        guard !parts.isEmpty else { return "Explorer v1 had no collections, tags or ratings to bring in." }
        return "Brought in " + ListFormatter.localizedString(byJoining: parts) + " from Explorer v1. Explorer v1 is unchanged."
    }
}
