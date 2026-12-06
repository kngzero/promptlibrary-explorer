import AppKit
import ArtOfficialFormats
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What Explorer is showing, for the device: the file, plus which part of it
/// (a Story shot, a .plib output, an enlarged Mood tile) and its place in the folder.
struct DevicePreviewTarget: Equatable, Sendable {
    let url: URL
    var variant: String?
    var index: Int?
    var count: Int?
}

/// One item made ready for the phone: a display-sized JPEG for pictures, the
/// file itself for video and audio the phone can play.
struct DevicePreviewItem: Sendable {
    enum Kind: String, Sendable {
        case image, video, audio
        /// Nothing the phone can show (a folder, a document).
        case none
        /// Video or audio in a format phones don't play.
        case unsupported
    }

    let id: String
    let kind: Kind
    let name: String
    let facts: String
    let mimeType: String?
    let data: Data?
    let fileURL: URL?

    /// The JSON the page receives ("now showing").
    /// The "item" event. `src` has no key: the page adds its own (the
    /// session's, or a paired phone's lasting one).
    func eventJSON(index: Int?, count: Int?) -> String {
        var object: [String: Any] = ["id": id, "kind": kind.rawValue, "name": name, "facts": facts]
        if data != nil || fileURL != nil {
            object["src"] = "/media/\(id)"
        }
        if let index, let count, count > 0 { object["index"] = index + 1; object["count"] = count }
        let json = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(data: json, encoding: .utf8) ?? "{}"
    }
}

enum DevicePreviewMedia {
    /// Longest side of pictures sent to the phone.
    static let maxPixelSize = 2560

    /// Formats phone browsers play (iOS Safari and Chrome on Android).
    static let playableVideo: [String: String] = ["mp4": "video/mp4", "m4v": "video/mp4", "mov": "video/quicktime"]
    static let playableAudio: [String: String] = [
        "mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/aac", "wav": "audio/wav",
        "aif": "audio/aiff", "aiff": "audio/aiff", "caf": "audio/x-caf", "flac": "audio/flac",
    ]

    /// Reads and prepares `target` (off the main actor).
    static func prepare(_ target: DevicePreviewTarget) -> DevicePreviewItem {
        let url = target.url
        let name = url.lastPathComponent
        let id = itemID(for: target)
        let ext = url.pathExtension.lowercased()

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue,
              CloudFileStatus.isLocallyAvailable(url)
        else {
            return DevicePreviewItem(id: id, kind: .none, name: name, facts: isDirectory.boolValue ? "Folder" : "Not on this Mac", mimeType: nil, data: nil, fileURL: nil)
        }

        if FileHelpers.isPlibFile(name) { return plib(target, id: id) }
        if FileHelpers.isAoeFile(name) {
            let image = AoeDocument.load(from: url)?.image
            return picture(image.flatMap(cgImage(from:)), id: id, name: name)
        }
        if FileHelpers.isArtOfficialDocumentFile(name) { return artOfficial(target, id: id) }

        if let mime = playableVideo[ext] {
            return DevicePreviewItem(id: id, kind: .video, name: name, facts: fileFacts(url), mimeType: mime, data: nil, fileURL: url)
        }
        if let mime = playableAudio[ext] {
            return DevicePreviewItem(id: id, kind: .audio, name: name, facts: fileFacts(url), mimeType: mime, data: nil, fileURL: url)
        }
        if FileHelpers.isVideoFile(name) || FileHelpers.isAudioFile(name) {
            return DevicePreviewItem(id: id, kind: .unsupported, name: name, facts: "\(ext.uppercased()) doesn't play on phones", mimeType: nil, data: nil, fileURL: nil)
        }
        if FileHelpers.isImageFile(name) {
            return picture(downsampled(url), id: id, name: name)
        }
        return DevicePreviewItem(id: id, kind: .none, name: name, facts: FileKindDescriber.description(forExtension: ext), mimeType: nil, data: nil, fileURL: nil)
    }

    // MARK: Kinds

    private static func plib(_ target: DevicePreviewTarget, id: String) -> DevicePreviewItem {
        let name = target.url.lastPathComponent
        guard let document = PlibDocument.load(from: target.url), !document.outputs.isEmpty else {
            return DevicePreviewItem(id: id, kind: .none, name: name, facts: "No output inside this file", mimeType: nil, data: nil, fileURL: nil)
        }
        let index = min(max(Int(target.variant ?? "0") ?? 0, 0), document.outputs.count - 1)
        let output = document.outputs[index]
        let facts = [document.subtitle, document.outputs.count > 1 ? "Output \(index + 1) of \(document.outputs.count)" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        switch document.mediaKind {
        case .image:
            let image = output.data.flatMap(downsampled(data:)) ?? output.image.flatMap(cgImage(from:))
            let item = picture(image, id: id, name: name)
            return DevicePreviewItem(id: id, kind: item.kind, name: name, facts: facts, mimeType: item.mimeType, data: item.data, fileURL: nil)
        case .video, .audio:
            guard let file = output.fileURL else {
                return DevicePreviewItem(id: id, kind: .none, name: name, facts: "The output isn't inside this file", mimeType: nil, data: nil, fileURL: nil)
            }
            let ext = file.pathExtension.lowercased()
            let mime = (document.mediaKind == .video ? playableVideo[ext] : playableAudio[ext]) ?? output.mimeType
            guard let mime else {
                return DevicePreviewItem(id: id, kind: .unsupported, name: name, facts: "\(ext.uppercased()) doesn't play on phones", mimeType: nil, data: nil, fileURL: nil)
            }
            return DevicePreviewItem(id: id, kind: document.mediaKind == .video ? .video : .audio, name: name, facts: facts, mimeType: mime, data: nil, fileURL: file)
        }
    }

    private static func artOfficial(_ target: DevicePreviewTarget, id: String) -> DevicePreviewItem {
        let name = target.url.lastPathComponent
        switch ArtOfficialDocument.read(from: target.url) {
        case .moodboard(let board):
            if let tileID = target.variant, let tile = board.tiles.first(where: { $0.id == tileID }),
               let asset = tile.assetId.flatMap({ board.asset(id: $0) })
            {
                return picture(asset.image.cgImage(maxPixelSize: maxPixelSize), id: id, name: name, facts: tile.caption ?? asset.name)
            }
            return picture(ArtOfficialRenderer.renderMoodboard(board, maxPixelSize: maxPixelSize), id: id, name: name, facts: "Mood board · \(board.imageTileCount) images")
        case .story(let story):
            guard let project = story.defaultProject else { break }
            let steps = project.storyboardSteps
            if let shotID = target.variant, let step = steps.first(where: { $0.shot.id == shotID }) {
                let image = (step.shot.thumb ?? step.shot.takes.lazy.compactMap(\.image).first)?.cgImage(maxPixelSize: maxPixelSize)
                    ?? ArtOfficialRenderer.renderStoryShot(step.shot, project: project, maxPixelSize: maxPixelSize)
                let description = step.shot.description.trimmingCharacters(in: .whitespacesAndNewlines)
                return picture(image, id: id, name: name, facts: [step.positionLabel, description.isEmpty ? nil : description].compactMap { $0 }.joined(separator: " · "))
            }
            return picture(ArtOfficialRenderer.renderStoryContactSheet(project, maxPixelSize: maxPixelSize), id: id, name: name, facts: "Story · \(project.shotCount) shots")
        case nil:
            break
        }
        return DevicePreviewItem(id: id, kind: .none, name: name, facts: "Couldn't read this file", mimeType: nil, data: nil, fileURL: nil)
    }

    private static func picture(_ image: CGImage?, id: String, name: String, facts: String? = nil) -> DevicePreviewItem {
        guard let image, let data = jpegData(image) else {
            return DevicePreviewItem(id: id, kind: .none, name: name, facts: "Couldn't read this picture", mimeType: nil, data: nil, fileURL: nil)
        }
        return DevicePreviewItem(id: id, kind: .image, name: name, facts: facts ?? "\(image.width) × \(image.height)", mimeType: "image/jpeg", data: data, fileURL: nil)
    }

    // MARK: Helpers

    /// Stable for the same file version and part, new when the file changes.
    static func itemID(for target: DevicePreviewTarget) -> String {
        let modified = (try? target.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let key = "\(target.url.standardizedFileURL.path)|\(target.variant ?? "")|\(modified)"
        return SHA256.hash(data: Data(key.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    static func downsampled(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return thumbnail(source)
    }

    static func downsampled(data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(source)
    }

    private static func thumbnail(_ source: CGImageSource) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func cgImage(from image: NSImage) -> CGImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        guard max(cg.width, cg.height) > maxPixelSize, let data = jpegData(cg) else { return cg }
        return downsampled(data: data) ?? cg
    }

    static func jpegData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func fileFacts(_ url: URL) -> String {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

extension FileKindDescriber {
    /// "PDF Document", "Text" … for files the phone can't show.
    static func description(forExtension ext: String) -> String {
        guard !ext.isEmpty else { return "Document" }
        return UTType(filenameExtension: ext)?.localizedDescription ?? "\(ext.uppercased()) File"
    }
}
