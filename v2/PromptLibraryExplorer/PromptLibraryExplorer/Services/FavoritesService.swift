import Foundation

/// Manages a set of favorited/pinned file paths.
///
/// The set is decoded from UserDefaults once and then served from memory;
/// every save writes through to UserDefaults.
final class FavoritesService {
    static let shared = FavoritesService()

    static let storageKey = "promptlibrary.favoritePaths"

    private let lock = NSLock()

    /// Change notices raised while the lock is held. They are posted only after
    /// it is released: observers (Spotlight, curation sync) read this store back
    /// synchronously, and posting under the lock deadlocked the main thread.
    private var pendingEvents: [CurationStoreKind] = []

    /// Releases the lock, then posts the change notices the critical section raised.
    private func unlockAndPost() {
        let events = pendingEvents
        pendingEvents = []
        lock.unlock()
        for kind in events { CurationStoreEvents.post(kind) }
    }
    private let defaults: UserDefaults
    private var cache: Set<String>?

    /// `defaults` is injectable for tests; the app uses `shared`.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func loadFavorites() -> Set<String> {
        lock.lock()
        defer { unlockAndPost() }
        return cachedFavorites()
    }

    func saveFavorites(_ favorites: Set<String>) {
        lock.lock()
        defer { unlockAndPost() }
        store(favorites)
    }

    func toggleFavorite(path: String) -> Bool {
        lock.lock()
        defer { unlockAndPost() }
        var favorites = cachedFavorites()
        if favorites.contains(path) {
            favorites.remove(path)
        } else {
            favorites.insert(path)
        }
        store(favorites)
        return favorites.contains(path)
    }

    func isFavorite(path: String) -> Bool {
        lock.lock()
        defer { unlockAndPost() }
        return cachedFavorites().contains(path)
    }

    // MARK: - Private (call with the lock held)

    private func cachedFavorites() -> Set<String> {
        if let cache { return cache }
        let decoded: Set<String>
        if let data = defaults.data(forKey: Self.storageKey),
           let value = try? JSONDecoder().decode(Set<String>.self, from: data)
        {
            decoded = value
        } else {
            decoded = []
        }
        cache = decoded
        return decoded
    }

    private func store(_ favorites: Set<String>) {
        cache = favorites
        if let data = try? JSONEncoder().encode(favorites) {
            defaults.set(data, forKey: Self.storageKey)
        }
        pendingEvents.append(.favorites)
    }
}
