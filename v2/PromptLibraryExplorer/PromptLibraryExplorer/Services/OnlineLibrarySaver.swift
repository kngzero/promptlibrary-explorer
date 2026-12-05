import ArtOfficialFormats
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes downloaded Art Official generations into a local folder, and keeps the
/// record of what has already been saved there.
///
/// Generated files never change once stored, so each one is downloaded once
/// into the app's online cache and saved from there. On the same APFS volume the
/// copy is a clone, so a saved file costs no extra disk space.
///
/// Layout: `<destination>/<web folder name or "Unsorted">/<created> <hash>.<ext>`,
/// where the hash is a short digest of the file's storage path (unique and
/// stable, whatever the prompt says). Reference images go in a `References`
/// subfolder and .plib files sit beside the images, both named after their
/// generation. Nothing is ever overwritten. PNG and JPEG files get the prompt and model
/// embedded so the explorer's prompt features work on them straight away; blind
/// generations get no prompt, matching the web app.
enum OnlineLibrarySaver {
    static let manifestName = ".artofficial-library.json"
    static let unsortedFolderName = "Unsorted"

    /// Storage path → path relative to the destination. A file the user later
    /// moves or renames stays recorded, so it isn't downloaded again.
    struct Manifest: Codable, Equatable {
        var version = 1
        var files: [String: String] = [:]
    }

    static func loadManifest(in destination: URL) -> Manifest {
        let url = destination.appendingPathComponent(manifestName)
        guard let data = try? Data(contentsOf: url), let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else {
            return Manifest()
        }
        return manifest
    }

    static func saveManifest(_ manifest: Manifest, in destination: URL) throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: destination.appendingPathComponent(manifestName), options: .atomic)
    }

    static func folderName(for generation: ArtOfficialGeneration, folders: [String: String]) -> String {
        guard let id = generation.folderID, let name = folders[id] else { return unsortedFolderName }
        let safe = sanitize(name)
        return safe.isEmpty ? unsortedFolderName : safe
    }

    static let referencesFolderName = "References"

    /// `2026-07-02 01.46.09 3f9a2c1b` for one output: creation time plus a short hash of its storage path.
    static func baseName(for generation: ArtOfficialGeneration, storagePath: String) -> String {
        "\(stamp(for: generation)) \(shortHash(storagePath))"
    }

    /// The output's file name as saved, with its extension.
    static func fileName(for generation: ArtOfficialGeneration, storagePath: String) -> String {
        let ext = (storagePath as NSString).pathExtension.lowercased()
        return baseName(for: generation, storagePath: storagePath) + "." + (ext.isEmpty ? "png" : ext)
    }

    /// Name for files that belong to the whole generation (.plib, reference images).
    static func generationBaseName(for generation: ArtOfficialGeneration) -> String {
        "\(stamp(for: generation)) \(shortHash(generation.id))"
    }

    static func stamp(for generation: ArtOfficialGeneration) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return generation.date.map(formatter.string(from:)) ?? "undated"
    }

    static func shortHash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// Strips characters Finder and the shell trip over, and caps the length.
    static func sanitize(_ text: String) -> String {
        let banned = CharacterSet(charactersIn: "/:\\?%*|\"<>\n\r\t")
        let cleaned = text.unicodeScalars.map { banned.contains($0) ? " " : String($0) }.joined()
        let collapsed = cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var result = String(collapsed.prefix(60)).trimmingCharacters(in: .whitespaces)
        while result.hasPrefix(".") { result.removeFirst() }
        return result
    }

    /// Copies one cached output into the destination and returns its URL. Never replaces an existing file.
    static func save(
        from source: URL,
        storagePath: String,
        generation: ArtOfficialGeneration,
        folders: [String: String],
        destination: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let folder = destination.appendingPathComponent(folderName(for: generation, folders: folders), isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = (storagePath as NSString).pathExtension.lowercased()
        let url = GeneratedImageFiles.uniqueURL(in: folder, baseName: baseName(for: generation, storagePath: storagePath), pathExtension: ext.isEmpty ? "png" : ext, fileManager: fileManager)
        // copyItem clones on APFS and fails rather than overwrite a file that appeared since the check.
        try fileManager.copyItem(at: source, to: url)

        if let prompt = generation.visiblePrompt, ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased()) {
            let metadata = ImageMetadataWriter.PromptMetadata(
                prompt: prompt, negativePrompt: "", model: generation.modelName ?? generation.modelTier ?? "",
                steps: "", sampler: "", cfgScale: "", seed: ""
            )
            // Best effort: an image the writer can't handle is still saved as downloaded.
            try? ImageMetadataWriter.write(metadata, to: url, mode: .mergeNonEmpty)
        }
        if let date = generation.date {
            try? fileManager.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
        }
        return url
    }

    /// Copies one cached reference image into `<folder>/References/<generation> ref <n>.<ext>`.
    static func saveReference(
        from source: URL,
        number: Int,
        generation: ArtOfficialGeneration,
        folders: [String: String],
        destination: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let folder = destination
            .appendingPathComponent(folderName(for: generation, folders: folders), isDirectory: true)
            .appendingPathComponent(referencesFolderName, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = source.pathExtension.isEmpty ? "jpg" : source.pathExtension.lowercased()
        let url = GeneratedImageFiles.uniqueURL(in: folder, baseName: "\(generationBaseName(for: generation)) ref \(number)", pathExtension: ext, fileManager: fileManager)
        try fileManager.copyItem(at: source, to: url)
        if let date = generation.date {
            try? fileManager.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
        }
        return url
    }

    // MARK: .plib

    /// The JSON the web app exports (src/services/plibExport.ts: a PromptEntry) and
    /// `PlibParser` reads, with every image embedded as a data URL.
    ///
    /// Blind generations carry no prompt words at all: no `prompt` and no
    /// `blindPrompt`, just `isBlind` and the `blindPresetId` that keeps the prompt,
    /// so a .plib never reveals what the web keeps hidden. (Explorer v1 wrote the
    /// generation's name as `blindPrompt`; v2 doesn't.)
    static func plibJSON(for generation: ArtOfficialGeneration, images: [URL], references: [URL]) throws -> Data {
        var info: [String: Any] = [
            "aspectRatio": generation.aspectRatio ?? "1:1",
            // The provider model id, as the web writes it (getModelIdForTier).
            "model": generation.plibModelID,
            "timestamp": generation.date.map { ISO8601DateFormatter().string(from: $0) } ?? generation.createdAt,
            "numberOfImages": generation.numberOfImages ?? images.count,
        ]
        if let tier = generation.modelTier { info["modelTier"] = ArtOfficialModels.normalizedTier(for: tier) ?? tier }
        if let resolution = generation.resolution { info["resolution"] = resolution }
        if let cost = generation.actualCost { info["actualCost"] = cost }

        var object: [String: Any] = [
            "id": generation.id,
            "isBlind": generation.isBlind == true,
            "generationInfo": info,
            "images": try images.map(dataURL(for:)),
            "referenceImages": try references.map(dataURL(for:)),
            "source": ArtOfficialConfig.webAppURL.absoluteString,
        ]
        if let name = generation.name, !name.isEmpty { object["name"] = name }
        if generation.isBlind == true {
            if let preset = generation.presetID, !preset.isEmpty { object["blindPresetId"] = preset }
        } else {
            object["prompt"] = generation.visiblePrompt ?? generation.title
        }
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    /// Writes `<folder>/<generation>.plib` and returns its URL. Never replaces an existing file.
    static func writePlib(
        for generation: ArtOfficialGeneration,
        images: [URL],
        references: [URL],
        folders: [String: String],
        destination: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let folder = destination.appendingPathComponent(folderName(for: generation, folders: folders), isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = GeneratedImageFiles.uniqueURL(in: folder, baseName: generationBaseName(for: generation), pathExtension: "plib", fileManager: fileManager)
        try plibJSON(for: generation, images: images, references: references).write(to: url, options: [.withoutOverwriting])
        if let date = generation.date {
            try? fileManager.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
        }
        return url
    }

    static func dataURL(for file: URL) throws -> String {
        let mime: String
        switch file.pathExtension.lowercased() {
        case "jpg", "jpeg": mime = "image/jpeg"
        case "webp": mime = "image/webp"
        case "gif": mime = "image/gif"
        default: mime = "image/png"
        }
        return "data:\(mime);base64," + (try Data(contentsOf: file)).base64EncodedString()
    }

    // MARK: Cache files (keyed by storage path, whose content never changes)

    static func cacheFileName(for storagePath: String) -> String {
        SHA256.hash(data: Data(storagePath.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func thumbnailCacheURL(for storagePath: String, in cache: URL) -> URL {
        cache.appendingPathComponent("thumbnails", isDirectory: true).appendingPathComponent(cacheFileName(for: storagePath))
    }

    /// Keeps the original's extension so ImageIO and the metadata writer recognise the copy.
    static func originalCacheURL(for storagePath: String, in cache: URL) -> URL {
        let ext = (storagePath as NSString).pathExtension.lowercased()
        let name = cacheFileName(for: storagePath) + (ext.isEmpty ? "" : "." + ext)
        return cache.appendingPathComponent("originals", isDirectory: true).appendingPathComponent(name)
    }

    /// The cached original, if it was downloaded before.
    static func cachedOriginal(for storagePath: String, in cache: URL, fileManager: FileManager = .default) -> URL? {
        let url = originalCacheURL(for: storagePath, in: cache)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    @discardableResult
    static func storeOriginal(_ data: Data, for storagePath: String, in cache: URL, fileManager: FileManager = .default) throws -> URL {
        let url = originalCacheURL(for: storagePath, in: cache)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// A ≤512 px JPEG of a full-size image, for generations that have no stored thumbnail.
    static func downscaledJPEG(_ data: Data, maxPixelSize: Int = 512) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
              ] as CFDictionary)
        else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
