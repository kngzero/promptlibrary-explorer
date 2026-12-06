import AppKit
import ArtOfficialFormats
import CryptoKit
import Foundation

/// One Art Official generation, read from its .plib: the output (image, video
/// or audio; a run can hold several), the reference images, the prompt and the
/// generation settings. Read leniently with JSONSerialization, so the page
/// opens files `PlibParser` would skip (video and audio runs).
struct PlibDocument {
    enum MediaKind: String {
        case image, video, audio

        var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    struct Media {
        /// The file's own bytes, when embedded (data URL or base64).
        let data: Data?
        /// A local file to play or copy: the referenced file, or the embedded
        /// bytes written to a temporary file (video and audio).
        let fileURL: URL?
        let image: NSImage?
        let mimeType: String?

        var pixelSize: CGSize? {
            guard let rep = image?.representations.first, rep.pixelsWide > 0 else { return nil }
            return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }

        var fileExtension: String {
            if let mimeType, let ext = Self.extensions[mimeType.lowercased()] { return ext }
            if let ext = fileURL?.pathExtension, !ext.isEmpty { return ext.lowercased() }
            return "png"
        }

        static let extensions: [String: String] = [
            "image/png": "png", "image/jpeg": "jpg", "image/jpg": "jpg", "image/webp": "webp", "image/gif": "gif",
            "video/mp4": "mp4", "video/quicktime": "mov", "video/webm": "webm",
            "audio/mpeg": "mp3", "audio/mp3": "mp3", "audio/wav": "wav", "audio/x-wav": "wav", "audio/wave": "wav",
            "audio/mp4": "m4a", "audio/aac": "aac", "audio/flac": "flac", "audio/ogg": "ogg",
        ]
    }

    let url: URL
    let mediaKind: MediaKind
    let outputs: [Media]
    let references: [Media]
    let prompt: String
    let isBlind: Bool
    let hint: String?
    let settingsRows: [(label: String, value: String)]
    let modelName: String?
    let rawJSON: String

    var fileName: String { url.lastPathComponent }

    /// "Video · Seedance 2.5"
    var subtitle: String {
        [mediaKind.title, modelName].compactMap { $0 }.joined(separator: " · ")
    }

    var settingsText: String {
        settingsRows.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
    }

    // MARK: Reading

    static func load(from url: URL) -> PlibDocument? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }

        let info = json["generationInfo"] as? [String: Any] ?? [:]
        let video = info["video"] as? [String: Any]
        let audio = info["audio"] as? [String: Any]
        let declaredKind = (json["mediaType"] as? String).flatMap(MediaKind.init(rawValue:))

        let outputStrings = (json["images"] as? [Any] ?? []).compactMap { $0 as? String }
        let referenceStrings = (json["referenceImages"] as? [Any] ?? []).compactMap { $0 as? String }
        guard !outputStrings.isEmpty || json["prompt"] != nil || json["blindPrompt"] != nil else { return nil }

        let kind = declaredKind ?? inferKind(outputStrings.first, video: video, audio: audio)
        let outputs = outputStrings.compactMap { media(from: $0, relativeTo: url, kind: kind) }
        let references = referenceStrings.compactMap { media(from: $0, relativeTo: url, kind: .image) }

        let text: (Any?) -> String? = { value in
            let string = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return string.isEmpty ? nil : string
        }
        let isBlind = (json["isBlind"] as? Bool) == true || text(json["blindPresetId"]) != nil
            || (json["blindPresetId"] as? NSNumber) != nil
        let prompt = isBlind ? "" : (text(json["prompt"]) ?? "")

        let modelID = text(video?["model"]) ?? text(info["model"]).flatMap { $0 == "N/A" ? nil : $0 }
        let modelName = modelID.map { ArtOfficialModels.displayName(for: $0) ?? $0 }

        var rows: [(String, String)] = []
        if let modelName { rows.append(("Model", modelName)) }
        if let tier = text(info["modelTier"]) { rows.append(("Tier", tier.replacingOccurrences(of: "_", with: " ").capitalized)) }
        switch kind {
        case .video:
            rows.append(("Mode", references.isEmpty ? "Text" : "Reference"))
        case .audio:
            if let task = text(audio?["task"]) { rows.append(("Task", task.capitalized)) }
        case .image:
            break
        }
        if let aspect = text(video?["aspectRatio"]) ?? text(info["aspectRatio"]), aspect != "N/A" {
            rows.append(("Aspect", aspect))
        }
        if let resolution = text(video?["resolution"]) ?? text(info["resolution"]) {
            rows.append(("Resolution", resolution))
        }
        if let seconds = number(video?["duration"]) ?? number(json["durationSeconds"]), seconds > 0 {
            rows.append(("Duration", seconds.rounded() == seconds ? "\(Int(seconds)) s" : String(format: "%.1f s", seconds)))
        }
        if let seed = number(info["seed"]) ?? number(video?["seed"]) {
            rows.append(("Seed", String(Int(seed))))
        }
        if let sound = video?["generateAudio"] as? Bool { rows.append(("Audio", sound ? "On" : "Off")) }
        if (video?["draft"] as? Bool) == true { rows.append(("Draft", "480p draft")) }
        if (info["transparentBackground"] as? Bool) == true { rows.append(("Background", "See-through")) }
        if let format = text(video?["outputFormat"]) ?? text(audio?["outputFormat"]) { rows.append(("Format", format.uppercased())) }
        if let count = number(info["numberOfImages"]), count > 1 { rows.append(("Outputs", String(Int(count)))) }
        if let hint = text(json["hint"]) { rows.append(("Hint", "“\(hint)”")) }
        if let date = date(from: info["timestamp"]) {
            rows.append(("Generated", date.formatted(date: .abbreviated, time: .shortened)))
        }

        return PlibDocument(
            url: url,
            mediaKind: kind,
            outputs: outputs,
            references: references,
            prompt: prompt,
            isBlind: isBlind,
            hint: text(json["hint"]),
            settingsRows: rows,
            modelName: modelName,
            rawJSON: readableJSON(json, fallback: data)
        )
    }

    // MARK: Private

    private static func inferKind(_ first: String?, video: [String: Any]?, audio: [String: Any]?) -> MediaKind {
        if video != nil { return .video }
        if audio != nil { return .audio }
        guard let first = first?.lowercased() else { return .image }
        if first.hasPrefix("data:video/") { return .video }
        if first.hasPrefix("data:audio/") { return .audio }
        let ext = (first.components(separatedBy: "?").first.map { ($0 as NSString).pathExtension } ?? "")
        if FileHelpers.isVideoFile("x.\(ext)") { return .video }
        if FileHelpers.isAudioFile("x.\(ext)") { return .audio }
        return .image
    }

    /// Decodes one entry of `images` / `referenceImages`: a data URL, raw
    /// base64, an absolute path or a path relative to the .plib. Remote URLs
    /// are skipped (never the network, as PlibParser).
    private static func media(from raw: String, relativeTo fileURL: URL, kind: MediaKind) -> Media? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        var data: Data?
        var mimeType: String?
        var localURL: URL?

        if value.hasPrefix("data:") {
            guard let comma = value.firstIndex(of: ",") else { return nil }
            let header = value[value.index(value.startIndex, offsetBy: 5)..<comma]
            mimeType = header.split(separator: ";").first.map(String.init)
            data = Data(base64Encoded: String(value[value.index(after: comma)...]), options: .ignoreUnknownCharacters)
        } else if value.hasPrefix("http://") || value.hasPrefix("https://") {
            return nil
        } else if FileHelpers.isLikelyBase64(value) {
            data = Data(base64Encoded: value, options: .ignoreUnknownCharacters)
        } else if FileHelpers.isLikelyAbsolutePath(value) {
            localURL = URL(fileURLWithPath: value)
        } else if let url = URL(string: value), url.isFileURL {
            localURL = url
        } else {
            localURL = fileURL.deletingLastPathComponent().appendingPathComponent(value)
        }

        if let localURL, !FileManager.default.fileExists(atPath: localURL.path) { return nil }
        guard data != nil || localURL != nil else { return nil }

        if mimeType == nil, let data { mimeType = sniffMimeType(data) }
        let isImage = kind == .image && (mimeType?.hasPrefix("image/") ?? true)
        let image: NSImage? = isImage ? (data.flatMap(NSImage.init(data:)) ?? localURL.flatMap(NSImage.init(contentsOf:))) : nil

        // Players need a file: write embedded video / audio once to a temporary file.
        var playable = localURL
        if !isImage, playable == nil, let data {
            let ext = Media.extensions[mimeType?.lowercased() ?? ""] ?? (kind == .audio ? "mp3" : "mp4")
            playable = temporaryFile(for: data, ext: ext)
        }
        return Media(data: data, fileURL: playable, image: image, mimeType: mimeType)
    }

    private static func temporaryFile(for data: Data, ext: String) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PlibMedia", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let digest = SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
        let target = folder.appendingPathComponent("\(digest).\(ext)")
        if FileManager.default.fileExists(atPath: target.path) { return target }
        return (try? data.write(to: target, options: .atomic)) != nil ? target : nil
    }

    private static func sniffMimeType(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if bytes.count >= 12, bytes[8...11] == [0x57, 0x45, 0x42, 0x50] { return "image/webp" }
        if bytes.count >= 8, bytes[4...7] == [0x66, 0x74, 0x79, 0x70] { return "video/mp4" }
        if bytes.starts(with: [0x49, 0x44, 0x33]) || bytes.starts(with: [0xFF, 0xFB]) { return "audio/mpeg" }
        if bytes.starts(with: [0x52, 0x49, 0x46, 0x46]) { return "audio/wav" }
        return nil
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber, !(value is Bool) { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    private static func date(from value: Any?) -> Date? {
        if let ms = number(value), ms > 0 {
            return Date(timeIntervalSince1970: ms > 1e11 ? ms / 1000 : ms)
        }
        guard let string = value as? String, !string.isEmpty else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: string) ?? ISO8601DateFormatter().date(from: string)
    }

    /// Pretty JSON, keys sorted, with long embedded media replaced by a size note.
    private static func readableJSON(_ json: [String: Any], fallback: Data) -> String {
        func shorten(_ value: Any) -> Any {
            if let string = value as? String, string.count > 300,
               string.hasPrefix("data:") || FileHelpers.isLikelyBase64(String(string.prefix(400)))
            {
                let kb = max(1, string.count * 3 / 4 / 1024)
                return "<embedded media, \(kb) KB>"
            }
            if let array = value as? [Any] { return array.map(shorten) }
            if let object = value as? [String: Any] { return object.mapValues(shorten) }
            return value
        }
        guard let object = shorten(json) as? [String: Any],
              let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: pretty, encoding: .utf8)
        else { return String(data: fallback, encoding: .utf8) ?? "" }
        return text
    }
}
