import AppKit
import AVFoundation
import Foundation
import SwiftUI

/// The user's online Art Official library: the sidebar's Online Library section
/// lists its folders, and picking one opens the Online Library page over the
/// browser to browse, download, and back up into a local folder.
///
/// Read-only against the server: it lists rows and downloads files, and never
/// changes or deletes anything there.
///
/// Stored generations never change, so every file (thumbnail or original) is
/// downloaded at most once into the online cache and reused from there for
/// previews, downloads and backups. "Clear Online Cache" empties only that
/// cache; saved files and the server are never touched by it.
@MainActor @Observable
final class OnlineLibraryStore {
    static let shared = OnlineLibraryStore()

    struct Item: Identifiable, Equatable, Sendable {
        let generation: ArtOfficialGeneration
        let path: String
        let index: Int

        var id: String { path }
        /// `2026-07-02 01.46.09 3f9a2c1b.png`: the name it's shown and saved under.
        var fileName: String { OnlineLibrarySaver.fileName(for: generation, storagePath: path) }
        var isVideo: Bool { generation.isVideo || ["mp4", "mov", "webm"].contains((path as NSString).pathExtension.lowercased()) }
        var isAudio: Bool { generation.isAudio || ["mp3", "wav", "m4a", "aac", "flac"].contains((path as NSString).pathExtension.lowercased()) }
        var isImage: Bool { !isVideo && !isAudio }
        /// Audio stem name for split tracks ("1-vocals.mp3" → "Vocals"), else nil.
        var trackName: String? {
            guard isAudio else { return nil }
            let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            guard let dash = stem.firstIndex(of: "-"), stem[..<dash].allSatisfy(\.isNumber) else { return nil }
            let name = stem[stem.index(after: dash)...].replacingOccurrences(of: "_", with: " ")
            return name.isEmpty ? nil : name.prefix(1).uppercased() + name.dropFirst()
        }
    }

    struct Progress: Equatable {
        var label: String
        var completed = 0
        var total = 0
        var failed = 0
    }

    struct CacheUsage: Equatable {
        var thumbnailBytes: Int64
        var originalBytes: Int64
        var totalBytes: Int64 { thumbnailBytes + originalBytes }
    }

    struct Outcome: Equatable {
        var message: String
        var isError: Bool
    }

    static let destinationKey = "onlineLibrary.destination"
    static let includeHiddenKey = "onlineLibrary.includeHidden"
    static let saveReferencesKey = "onlineLibrary.saveReferences"
    static let pageSize = 60

    private(set) var items: [Item] = []
    private(set) var folders: [ArtOfficialFolder] = []
    private(set) var isLoading = false
    private(set) var canLoadMore = false
    private(set) var hasLoaded = false
    var lastError: String?
    var selection: Set<String> = []
    /// The item the details column shows: the last one clicked.
    var focusedID: String?
    /// The full-size preview over the page (Space / Return, or a double-click).
    var previewOpen = false
    /// Tiles per grid row, reported by the grid, so ↑ and ↓ move by a row.
    var columnsPerRow = 1
    private(set) var progress: Progress?
    /// Every generation matching the current source, media and search (nil until known).
    private(set) var totalCount: Int?
    /// Every generation in the library (All, any media, no search): the sidebar's count.
    private(set) var libraryTotal: Int?
    /// When the listing last came back from the server.
    private(set) var lastLoaded: Date?
    var outcome: Outcome?
    /// Storage path → path relative to the download folder, for everything saved there.
    private(set) var savedFiles: [String: String] = [:]
    private(set) var cacheUsage: CacheUsage?

    var filter: OnlineLibraryFilter = .all {
        didSet { if filter != oldValue { Task { await reload() } } }
    }

    /// All / Images / Videos / Audio, like the web's media switch.
    var media: OnlineLibraryMedia = .all {
        didSet { if media != oldValue { Task { await reload() } } }
    }

    /// Prompt search, as on the web. Typing reloads after a short pause.
    var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            searchDebounce?.cancel()
            searchDebounce = Task {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                await reload()
            }
        }
    }

    /// The online source shown on the Online Library page; nil while the page is closed.
    private(set) var page: OnlineLibraryFilter?

    var isPageOpen: Bool { page != nil }

    var destination: URL {
        didSet {
            defaults.set(destination.path, forKey: Self.destinationKey)
            reloadManifest()
        }
    }

    /// Whether Back Up All New includes generations hidden on the web. Browsing
    /// always shows them only under the Hidden source, like the web app.
    var includeHidden: Bool {
        didSet { defaults.set(includeHidden, forKey: Self.includeHiddenKey) }
    }

    /// Whether downloads also save each generation's reference images.
    var saveReferences: Bool {
        didSet { defaults.set(saveReferences, forKey: Self.saveReferencesKey) }
    }

    var isDownloading: Bool { progress != nil }

    static var defaultDestination: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        return pictures.appendingPathComponent("Art Official Library", isDirectory: true)
    }

    nonisolated static let cacheDirectory: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return caches.appendingPathComponent(AppIdentity.cacheFolderName + "/online-library", isDirectory: true)
    }()

    @ObservationIgnored private let account: ArtOfficialAccount
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let imageCache = NSCache<NSString, NSImage>()
    @ObservationIgnored private var signedURLs: [String: (url: URL, expires: Date)] = [:]
    @ObservationIgnored private var thumbnailTasks: [String: Task<NSImage?, Never>] = [:]
    @ObservationIgnored private var missingThumbnails: Set<String> = []
    @ObservationIgnored private var downloadTask: Task<Void, Never>?
    @ObservationIgnored private var outcomeDismissal: Task<Void, Never>?
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var searchDebounce: Task<Void, Never>?

    init(account: ArtOfficialAccount? = nil, defaults: UserDefaults = .standard) {
        self.account = account ?? .shared
        self.defaults = defaults
        destination = defaults.string(forKey: Self.destinationKey).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Self.defaultDestination
        includeHidden = defaults.bool(forKey: Self.includeHiddenKey)
        saveReferences = defaults.object(forKey: Self.saveReferencesKey) as? Bool ?? true
        imageCache.countLimit = 400
        reloadManifest()
    }

    var folderNames: [String: String] {
        Dictionary(folders.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Page

    /// Opens the Online Library page on `filter` (a sidebar row).
    func open(_ filter: OnlineLibraryFilter) {
        page = filter
        if self.filter != filter {
            self.filter = filter
        } else if !hasLoaded, !isLoading {
            Task { await reload() }
        }
    }

    func closePage() {
        page = nil
        selection = []
        focusedID = nil
        previewOpen = false
    }

    var focusedItem: Item? {
        guard let focusedID else { return nil }
        return items.first { $0.id == focusedID }
    }

    /// Where `item` was saved in the download folder, if it still exists there.
    func savedURL(for item: Item) -> URL? {
        guard let relative = savedFiles[item.path] else { return nil }
        let url = destination.appendingPathComponent(relative)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func isSaved(_ item: Item) -> Bool { savedFiles[item.path] != nil }

    /// The full-size image for the details preview, from the online cache
    /// (downloaded into it once if needed). Nil for video and audio.
    func previewImage(for item: Item) async -> NSImage? {
        guard item.isImage, let url = await original(item.path) else { return nil }
        return await Task.detached { NSImage(contentsOf: url) }.value
    }

    /// A generation's reference image (from the references bucket), cached like everything else.
    func referenceImage(_ path: String) async -> NSImage? {
        let key = "ref:" + path as NSString
        if let cached = imageCache.object(forKey: key) { return cached }
        guard let url = await original(path, bucket: ArtOfficialConfig.referencesBucket),
              let image = await Task.detached(operation: { NSImage(contentsOf: url) }).value
        else { return nil }
        imageCache.setObject(image, forKey: key)
        return image
    }

    /// A short-lived streaming URL for a video or audio file (signed, reused while fresh),
    /// or the cached copy when it was downloaded before.
    func playbackURL(for item: Item) async -> URL? {
        if let cached = OnlineLibrarySaver.cachedOriginal(for: item.path, in: Self.cacheDirectory) { return cached }
        return try? await signed([item.path])[item.path]
    }

    /// The draft a final video was made from, when it's on this page.
    func draftItem(for item: Item) -> Item? {
        guard let draft = item.generation.draftOf else { return nil }
        return items.first { $0.generation.id == draft }
    }

    /// Generations of each kind on this page, for the header line.
    var loadedGenerationCount: Int { Set(items.map(\.generation.id)).count }

    func title(for filter: OnlineLibraryFilter) -> String {
        switch filter {
        case .all: return "All Generations"
        case .favorites: return "Favorites"
        case .unsorted: return "Unsorted"
        case .hidden: return "Hidden"
        case let .folder(id): return folders.first { $0.id == id }?.name ?? "Folder"
        }
    }

    // MARK: Listing

    /// The web folders for the sidebar, without listing any generations.
    func refreshFolders() async {
        guard account.isSignedIn else { return }
        let api = account.api
        do {
            folders = try await account.withSession { try await api.folders($0) }
        } catch {
            lastError = Self.message(for: error)
        }
    }

    func reload() async {
        loadGeneration += 1
        totalCount = nil
        items = []
        selection = []
        focusedID = nil
        previewOpen = false
        canLoadMore = false
        await loadPage(offset: 0, token: loadGeneration, includeFolders: true)
    }

    func loadMore() async {
        guard canLoadMore, !isLoading else { return }
        let rowsLoaded = Set(items.map(\.generation.id)).count
        await loadPage(offset: rowsLoaded, token: loadGeneration, includeFolders: false)
    }

    private func loadPage(offset: Int, token: Int, includeFolders: Bool) async {
        guard account.isSignedIn else { return }
        isLoading = true
        lastError = nil
        defer { if token == loadGeneration { isLoading = false } }
        let filter = filter
        let media = media
        let search = searchText
        do {
            let api = account.api
            if includeFolders {
                folders = try await account.withSession { try await api.folders($0) }
            }
            let rows = try await account.withSession {
                try await api.generations($0, filter: filter, includeHidden: false, media: media, search: search, offset: offset, limit: Self.pageSize)
            }
            guard token == loadGeneration else { return }
            items += Self.items(from: rows)
            canLoadMore = rows.count == Self.pageSize
            hasLoaded = true
            lastLoaded = Date()
            if offset == 0 {
                // The total for the header ("1,284 generations"); the listing works without it.
                if canLoadMore {
                    let total = try? await account.withSession {
                        try await api.generationCount($0, filter: filter, includeHidden: false, media: media, search: search)
                    }
                    if token == loadGeneration { totalCount = total ?? nil }
                } else {
                    totalCount = rows.count
                }
                if filter == .all, media == .all, search.trimmingCharacters(in: .whitespaces).isEmpty, let totalCount {
                    libraryTotal = totalCount
                }
            }
            // One signing request for the page's thumbnails, instead of one per tile.
            // Audio has no thumbnails.
            let thumbs = rows.filter { !$0.isAudio }.flatMap { ($0.outputPaths ?? []).map(ArtOfficialAPI.thumbnailPath(for:)) }
            _ = try? await signed(thumbs)
        } catch {
            guard token == loadGeneration else { return }
            lastError = Self.message(for: error)
        }
    }

    static func items(from rows: [ArtOfficialGeneration]) -> [Item] {
        rows.flatMap { row in
            (row.outputPaths ?? []).enumerated().map { Item(generation: row, path: $1, index: $0) }
        }
    }

    // MARK: Thumbnails

    func thumbnail(for item: Item) async -> NSImage? {
        if let cached = imageCache.object(forKey: item.path as NSString) { return cached }
        if let running = thumbnailTasks[item.path] { return await running.value }
        let task = Task<NSImage?, Never> { await self.loadThumbnail(for: item) }
        thumbnailTasks[item.path] = task
        let image = await task.value
        thumbnailTasks[item.path] = nil
        if let image { imageCache.setObject(image, forKey: item.path as NSString) }
        return image
    }

    private func loadThumbnail(for item: Item) async -> NSImage? {
        // Audio tiles draw a waveform instead.
        guard !item.isAudio else { return nil }
        let cache = Self.cacheDirectory
        let file = OnlineLibrarySaver.thumbnailCacheURL(for: item.path, in: cache)
        if let image = NSImage(contentsOf: file) { return image }

        let thumbPath = ArtOfficialAPI.thumbnailPath(for: item.path)
        var data: Data?
        if !missingThumbnails.contains(thumbPath), let url = try? await signed([thumbPath])[thumbPath] {
            data = try? await account.api.download(url, timeout: 60)
        }
        if data == nil {
            missingThumbnails.insert(thumbPath)
            if item.isVideo {
                // No stored thumbnail: take one frame from the stream. AVFoundation
                // reads only the bytes it needs, never the whole clip.
                data = await Self.posterFrame(from: await playbackURL(for: item))
            } else if let original = await original(item.path) {
                // Older images have no stored thumbnail: shrink the original, which
                // stays cached so a later download doesn't fetch it again.
                data = await Task.detached { (try? Data(contentsOf: original)).flatMap { OnlineLibrarySaver.downscaledJPEG($0) } }.value
            }
        }
        guard let data, let image = NSImage(data: data) else { return nil }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return image
    }

    /// A ≤512 px JPEG of a video's first second, or nil.
    nonisolated static func posterFrame(from url: URL?) async -> Data? {
        guard let url else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 512, height: 512)
        guard let (image, _) = try? await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)) else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }

    /// Cache key for a stored object: outputs by their path, other buckets prefixed.
    nonisolated static func cacheKey(_ path: String, bucket: String) -> String {
        bucket == ArtOfficialConfig.outputsBucket ? path : bucket + "/" + path
    }

    /// The stored file from the online cache, downloading it into the cache first if needed.
    func original(_ path: String, bucket: String = ArtOfficialConfig.outputsBucket) async -> URL? {
        let cache = Self.cacheDirectory
        let key = Self.cacheKey(path, bucket: bucket)
        if let cached = OnlineLibrarySaver.cachedOriginal(for: key, in: cache) { return cached }
        guard let url = try? await signed([path], bucket: bucket)[path], let data = try? await account.api.download(url) else { return nil }
        return await Task.detached { try? OnlineLibrarySaver.storeOriginal(data, for: key, in: cache) }.value
    }

    /// Signed URLs for `paths`, reusing ones that are still good for five minutes.
    private func signed(_ paths: [String], bucket: String = ArtOfficialConfig.outputsBucket) async throws -> [String: URL] {
        let now = Date()
        var result: [String: URL] = [:]
        var missing: [String] = []
        for path in Set(paths) {
            if let entry = signedURLs[bucket + "/" + path], entry.expires.timeIntervalSince(now) > 300 {
                result[path] = entry.url
            } else {
                missing.append(path)
            }
        }
        guard !missing.isEmpty else { return result }
        let api = account.api
        let fresh = try await account.withSession { try await api.signedURLs($0, paths: missing, bucket: bucket) }
        let expires = now.addingTimeInterval(3600)
        for (path, url) in fresh {
            signedURLs[bucket + "/" + path] = (url, expires)
            result[path] = url
        }
        return result
    }

    // MARK: Download and back up

    func downloadSelection() {
        download(items.filter { selection.contains($0.id) })
    }

    func download(_ chosen: [Item]) {
        runJob(label: "Downloading") { store in try await store.download(chosen, label: "Downloading") }
    }

    /// Everything in the online library (all folders) that isn't in the destination yet.
    func backUpAllNew() {
        let includeHidden = includeHidden
        runJob(label: "Backing up") { store in
            var all: [Item] = []
            var offset = 0
            let api = store.account.api
            while true {
                try Task.checkCancellation()
                store.progress?.label = "Listing online library (\(offset) found)"
                let rows = try await store.account.withSession {
                    try await api.generations($0, filter: .all, includeHidden: includeHidden, offset: offset, limit: 200)
                }
                all += Self.items(from: rows)
                if rows.count < 200 { break }
                offset += rows.count
            }
            if store.folders.isEmpty {
                store.folders = (try? await store.account.withSession { try await api.folders($0) }) ?? []
            }
            try await store.download(all, label: "Backing up")
        }
    }

    func cancelDownloads() {
        downloadTask?.cancel()
    }

    /// One download job at a time, with progress, cancellation and an outcome banner.
    private func runJob(label: String, _ work: @escaping (OnlineLibraryStore) async throws -> Void) {
        guard downloadTask == nil else { return }
        outcome = nil
        progress = Progress(label: label)
        downloadTask = Task {
            defer {
                progress = nil
                downloadTask = nil
            }
            do {
                try await work(self)
            } catch is CancellationError {
                outcome = Outcome(message: "Stopped. Files already saved stay in \(destination.lastPathComponent).", isError: false)
            } catch ArtOfficialError.cancelled {
                outcome = Outcome(message: "Stopped. Files already saved stay in \(destination.lastPathComponent).", isError: false)
            } catch {
                outcome = Outcome(message: Self.message(for: error), isError: true)
            }
            scheduleOutcomeDismissal()
        }
    }

    /// The result banner clears itself: after 6 s, or 12 s for an error.
    private func scheduleOutcomeDismissal() {
        guard let shown = outcome else { return }
        outcomeDismissal?.cancel()
        outcomeDismissal = Task {
            try? await Task.sleep(for: .seconds(shown.isError ? 12 : 6))
            guard !Task.isCancelled, outcome == shown else { return }
            withAnimation(.easeOut(duration: 0.2)) { outcome = nil }
        }
    }

    func dismissOutcome() {
        outcomeDismissal?.cancel()
        outcome = nil
    }

    private func download(_ chosen: [Item], label: String) async throws {
        let pending = chosen.filter { savedFiles[$0.path] == nil }
        progress = Progress(label: label, total: pending.count)
        guard !pending.isEmpty else {
            outcome = Outcome(message: "Everything is already saved in \(destination.lastPathComponent).", isError: false)
            return
        }
        let destination = destination
        let folders = folderNames
        let api = account.api
        let cache = Self.cacheDirectory
        var manifest = OnlineLibrarySaver.loadManifest(in: destination)
        var saved = 0
        var fromCache = 0

        for start in stride(from: 0, to: pending.count, by: 8) {
            try Task.checkCancellation()
            let chunk = Array(pending[start..<min(start + 8, pending.count)])
            // Files never change once stored: anything already in the online cache is
            // saved from there, and only the rest is signed and downloaded.
            let uncached = chunk.filter { OnlineLibrarySaver.cachedOriginal(for: $0.path, in: cache) == nil }
            let urls = try await signed(uncached.map(\.path))

            let results = await withTaskGroup(of: (Item, URL?, Bool).self) { group in
                for item in chunk {
                    group.addTask {
                        var source = OnlineLibrarySaver.cachedOriginal(for: item.path, in: cache)
                        let wasCached = source != nil
                        if source == nil, let url = urls[item.path], let data = try? await api.download(url) {
                            source = try? OnlineLibrarySaver.storeOriginal(data, for: item.path, in: cache)
                        }
                        guard let source else { return (item, nil, false) }
                        let file = try? await Task.detached {
                            try OnlineLibrarySaver.save(from: source, storagePath: item.path, generation: item.generation, folders: folders, destination: destination)
                        }.value
                        return (item, file, wasCached)
                    }
                }
                var collected: [(Item, URL?, Bool)] = []
                for await result in group { collected.append(result) }
                return collected
            }

            for (item, file, wasCached) in results {
                if wasCached, file != nil { fromCache += 1 }
                if let file {
                    record(file, for: item.path, in: &manifest, destination: destination)
                    saved += 1
                } else {
                    progress?.failed += 1
                }
                progress?.completed += 1
            }
            try? OnlineLibrarySaver.saveManifest(manifest, in: destination)
        }

        var references = 0
        if saveReferences {
            let generations = Self.uniqueGenerations(pending)
            references = try await saveReferences(for: generations, manifest: &manifest, folders: folders, destination: destination)
            try? OnlineLibrarySaver.saveManifest(manifest, in: destination)
        }

        let failed = progress?.failed ?? 0
        var message = "Saved \(saved) \(saved == 1 ? "file" : "files") to \(destination.lastPathComponent)."
        if references > 0 { message += " Also saved \(references) reference \(references == 1 ? "image" : "images")." }
        if fromCache > 0 { message += " \(fromCache) came from the online cache without downloading." }
        if failed > 0 { message += " \(failed) couldn't be downloaded; run it again to retry them." }
        outcome = Outcome(message: message, isError: failed > 0 && saved == 0)
    }

    /// Copies each generation's reference images into its folder's References
    /// subfolder, once per generation. Returns how many were saved.
    private func saveReferences(
        for generations: [ArtOfficialGeneration],
        manifest: inout OnlineLibrarySaver.Manifest,
        folders: [String: String],
        destination: URL
    ) async throws -> Int {
        var count = 0
        for generation in generations {
            for (offset, path) in (generation.referencePaths ?? []).enumerated() {
                try Task.checkCancellation()
                let key = Self.referenceManifestKey(generation: generation, path: path)
                guard manifest.files[key] == nil, let source = await original(path, bucket: ArtOfficialConfig.referencesBucket) else { continue }
                let file = try? await Task.detached {
                    try OnlineLibrarySaver.saveReference(from: source, number: offset + 1, generation: generation, folders: folders, destination: destination)
                }.value
                if let file {
                    record(file, for: key, in: &manifest, destination: destination)
                    count += 1
                }
            }
        }
        return count
    }

    // MARK: .plib

    /// Whether the signed-in plan may download `chosen` as .plib (the web app's rule),
    /// and why not when it can't.
    func plibAvailability(for chosen: [Item]) -> (allowed: Bool, reason: String?) {
        let images = chosen.filter(\.isImage)
        guard !images.isEmpty else { return (false, "Only images can be saved as .plib.") }
        guard let profile = account.profile else { return (false, "Loading your plan…") }
        let needsBlind = images.contains { $0.generation.isBlind == true }
        if profile.canDownloadPlib(blind: needsBlind) { return (true, nil) }
        return (false, needsBlind
            ? "Blind .plib downloads come with \(ArtOfficialPlan.visionary.andUp)."
            : ".plib downloads come with \(ArtOfficialPlan.creator.andUp).")
    }

    func downloadPlibForSelection() {
        downloadPlib(items.filter { selection.contains($0.id) })
    }

    /// One .plib per generation, with every output and reference image embedded.
    func downloadPlib(_ chosen: [Item]) {
        guard plibAvailability(for: chosen).allowed else { return }
        let generations = Self.uniqueGenerations(chosen.filter(\.isImage))
        runJob(label: "Saving .plib") { store in
            store.progress = Progress(label: "Saving .plib", total: generations.count)
            let destination = store.destination
            let folders = store.folderNames
            var manifest = OnlineLibrarySaver.loadManifest(in: destination)
            var saved = 0
            var skipped = 0
            for generation in generations {
                try Task.checkCancellation()
                let key = "plib:" + generation.id
                if manifest.files[key] != nil {
                    skipped += 1
                } else {
                    var images: [URL] = []
                    for path in generation.outputPaths ?? [] {
                        if let url = await store.original(path) { images.append(url) }
                    }
                    var references: [URL] = []
                    for path in generation.referencePaths ?? [] {
                        if let url = await store.original(path, bucket: ArtOfficialConfig.referencesBucket) { references.append(url) }
                    }
                    let file: URL? = images.isEmpty ? nil : try? await Task.detached { [images, references] in
                        try OnlineLibrarySaver.writePlib(for: generation, images: images, references: references, folders: folders, destination: destination)
                    }.value
                    if let file {
                        store.record(file, for: key, in: &manifest, destination: destination)
                        saved += 1
                    } else {
                        store.progress?.failed += 1
                    }
                }
                store.progress?.completed += 1
                try? OnlineLibrarySaver.saveManifest(manifest, in: destination)
            }
            let failed = store.progress?.failed ?? 0
            var message = "Saved \(saved) .plib \(saved == 1 ? "file" : "files") to \(destination.lastPathComponent)."
            if skipped > 0 { message += " \(skipped) already saved." }
            if failed > 0 { message += " \(failed) couldn't be downloaded; run it again to retry them." }
            store.outcome = Outcome(message: message, isError: failed > 0 && saved == 0)
        }
    }

    // MARK: Saved-file record

    private func record(_ file: URL, for key: String, in manifest: inout OnlineLibrarySaver.Manifest, destination: URL) {
        let relative = String(file.path.dropFirst(destination.path.count + 1))
        manifest.files[key] = relative
        savedFiles[key] = relative
    }

    static func referenceManifestKey(generation: ArtOfficialGeneration, path: String) -> String {
        "ref:\(generation.id):\(path)"
    }

    static func uniqueGenerations(_ items: [Item]) -> [ArtOfficialGeneration] {
        var seen = Set<String>()
        return items.compactMap { seen.insert($0.generation.id).inserted ? $0.generation : nil }
    }

    func isPlibSaved(_ item: Item) -> Bool { savedFiles["plib:" + item.generation.id] != nil }

    private func reloadManifest() {
        savedFiles = OnlineLibrarySaver.loadManifest(in: destination).files
    }

    // MARK: Keyboard and preview

    /// Bare keys on the Online Library page. Esc steps back: the preview, then
    /// the selection (as in the browser), then the page. Space or Return toggles
    /// the preview; ← → move by item and ↑ ↓ by grid row (← → only in the
    /// preview). Every bare key stops here, so nothing reaches the hidden browser.
    /// ⌘A and ⌥⌘A are Edit ▸ Select All / Deselect All.
    func handleKey(_ keyCode: UInt16) -> Bool {
        switch KeyCode(rawValue: keyCode) {
        case .escape:
            if previewOpen {
                previewOpen = false
            } else if !selection.isEmpty {
                selection = []
            } else {
                closePage()
            }
        case .space, .returnKey:
            if previewOpen {
                previewOpen = false
            } else if !items.isEmpty {
                if focusedItem == nil { focus(items[0]) }
                previewOpen = true
            }
        case .leftArrow: moveFocus(by: -1)
        case .rightArrow: moveFocus(by: 1)
        case .upArrow: if !previewOpen { moveFocus(by: -max(1, columnsPerRow)) }
        case .downArrow: if !previewOpen { moveFocus(by: max(1, columnsPerRow)) }
        default: break
        }
        return true
    }

    func selectAll() {
        selection = Set(items.map(\.id))
    }

    func focus(_ item: Item) {
        focusedID = item.id
        selection = [item.id]
    }

    func moveFocus(by offset: Int) {
        guard !items.isEmpty else { return }
        let current = focusedID.flatMap { id in items.firstIndex { $0.id == id } }
        let target = current.map { min(max($0 + offset, 0), items.count - 1) } ?? 0
        focus(items[target])
        if target >= items.count - 4 { Task { await loadMore() } }
    }

    var focusedIndex: Int? {
        focusedID.flatMap { id in items.firstIndex { $0.id == id } }
    }

    // MARK: Cache

    func refreshCacheSize() async {
        let cache = Self.cacheDirectory
        cacheUsage = await Task.detached {
            CacheUsage(
                thumbnailBytes: Self.directorySize(cache.appendingPathComponent("thumbnails")),
                originalBytes: Self.directorySize(cache.appendingPathComponent("originals"))
            )
        }.value
    }

    /// Empties the online cache (thumbnails and originals). Never touches saved files or the server;
    /// the next preview or download of a cleared file fetches it again.
    func clearCache() async {
        thumbnailTasks.values.forEach { $0.cancel() }
        thumbnailTasks = [:]
        imageCache.removeAllObjects()
        signedURLs = [:]
        missingThumbnails = []
        await Task.detached { try? FileManager.default.removeItem(at: Self.cacheDirectory) }.value
        await refreshCacheSize()
    }

    nonisolated private static func directorySize(_ directory: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            total += Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return total
    }

    // MARK: Account changes

    /// Drops everything listed for the previous account (the thumbnail cache stays; it's keyed by storage path).
    func resetForSignOut() {
        loadGeneration += 1
        downloadTask?.cancel()
        page = nil
        previewOpen = false
        items = []
        folders = []
        selection = []
        focusedID = nil
        signedURLs = [:]
        hasLoaded = false
        canLoadMore = false
        lastError = nil
        totalCount = nil
        libraryTotal = nil
    }

    /// The sidebar's count before the page has been opened (one count-only read).
    func refreshLibraryTotal() async {
        guard account.isSignedIn else { return }
        let api = account.api
        if let total = try? await account.withSession({ try await api.generationCount($0, filter: .all, includeHidden: false) }) {
            libraryTotal = total
        }
    }

    static func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
