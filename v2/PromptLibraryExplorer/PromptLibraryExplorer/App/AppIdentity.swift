import Foundation

// MARK: - App identity (v2 beta)
//
// PromptLibrary Explorer v2 ships as a separate beta app next to v1, which
// stays installed and untouched (owner, 2026-12-04). Everything that would let
// the two share state lives here, so the beta never reads or writes v1's data:
//   - Application Support folder (collections, ingest, indexes, OCR)
//   - Caches folder (thumbnails, edit previews, online library)
//   - the Keychain item holding the Art Official session
//   - the automation URL scheme (v1 keeps promptlibrary://)
// The bundle id (com.artofficial.promptlibrary-explorer.beta) gives the beta
// its own UserDefaults and Spotlight index as well.
enum AppIdentity {
    static let isBeta = true
    static let displayName = "PromptLibrary Explorer Beta"
    /// `~/Library/Application Support/<this>`. v1 uses "PromptLibraryExplorer".
    static let supportFolderName = "PromptLibraryExplorer Beta"
    /// `~/Library/Caches/<this>/…`. v1 uses "com.artofficial.promptlibrary-explorer".
    static let cacheFolderName = "com.artofficial.promptlibrary-explorer.beta"
    static let keychainService = "com.artofficial.promptlibrary-explorer.beta.account"
    static let urlScheme = "promptlibrary-beta"

    static func applicationSupport(_ fileManager: FileManager = .default) -> URL? {
        fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(supportFolderName, isDirectory: true)
    }

    static func caches(_ subpath: String, _ fileManager: FileManager = .default) -> URL {
        fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent(cacheFolderName, isDirectory: true)
            .appendingPathComponent(subpath, isDirectory: true)
    }
}
