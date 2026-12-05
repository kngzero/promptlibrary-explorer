import AppKit
import ArtOfficialFormats
import Foundation

/// Everything the .aoe window shows, read once from the file: the element's
/// picture, Stack's analysis, the source fields and a readable copy of the JSON.
struct AoeDocument {
    let url: URL
    let image: NSImage?
    /// The picture's own bytes when the file embeds them (base64 / data URI),
    /// so Save Image… can write them unchanged.
    let imageData: Data?
    let mimeType: String?
    let analysis: PromptAnalysis?
    let fullPrompt: String
    let model: String?
    let mode: String?
    let hint: String?
    let date: Date?
    /// Pretty-printed JSON with the embedded picture's base64 shortened.
    let rawJSON: String

    var fileName: String { url.lastPathComponent }

    /// Analysis rows after Full Prompt: Brief, Subject … Mood (PromptAnalysis.segments).
    var analysisRows: [(label: String, key: String, value: String)] {
        (analysis?.segments ?? []).filter { $0.key != "fullPrompt" }
    }

    var modelName: String? {
        ArtOfficialModels.displayName(for: model)
    }

    /// "2048 × 2560 · PNG inside the file · Nov 21, 2026, 4:12 PM"
    var factsLine: String {
        var parts: [String] = []
        if let image, let rep = image.representations.first, rep.pixelsWide > 0 {
            parts.append("\(rep.pixelsWide) × \(rep.pixelsHigh)")
        }
        if let format = formatName {
            parts.append(imageData == nil ? format : "\(format) inside the file")
        }
        if let date {
            parts.append(date.formatted(date: .abbreviated, time: .shortened))
        }
        return parts.joined(separator: " · ")
    }

    private var formatName: String? {
        guard let mimeType, let slash = mimeType.firstIndex(of: "/") else { return nil }
        let subtype = mimeType[mimeType.index(after: slash)...].uppercased()
        return subtype == "JPEG" ? "JPG" : subtype
    }

    /// Reads and decodes `url`. Nil when it isn't readable .aoe JSON.
    static func load(from url: URL) -> AoeDocument? {
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(AoeFile.self, from: data)
        else { return nil }

        let (image, imageData) = decodeImage(file.image)
        let analysis = file.analysis
        let trimmed: (String?) -> String? = { value in
            let text = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? nil : text
        }
        let fullPrompt = trimmed(analysis?.fullPrompt) ?? trimmed(file.hint) ?? trimmed(analysis?.shortDescription) ?? ""

        return AoeDocument(
            url: url,
            image: image,
            imageData: imageData,
            mimeType: trimmed(file.image?.mimeType) ?? (imageData.flatMap(sniffMimeType)),
            analysis: analysis,
            fullPrompt: fullPrompt,
            model: trimmed(file.model),
            mode: trimmed(file.mode),
            hint: trimmed(file.hint),
            date: file.timestamp.map { Date(timeIntervalSince1970: $0 / 1000) },
            rawJSON: readableJSON(data)
        )
    }

    // MARK: Private

    private static func decodeImage(_ block: AoeImageBlock?) -> (NSImage?, Data?) {
        guard let block else { return (nil, nil) }
        if let base64 = block.base64?.trimmingCharacters(in: .whitespacesAndNewlines), !base64.isEmpty,
           let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
           let image = NSImage(data: data)
        {
            return (image, data)
        }
        if let preview = block.previewUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !preview.isEmpty {
            // Local sources only (never the network), as AoeParser does.
            if preview.hasPrefix("data:"), let comma = preview.firstIndex(of: ","),
               let data = Data(base64Encoded: String(preview[preview.index(after: comma)...]), options: .ignoreUnknownCharacters),
               let image = NSImage(data: data)
            {
                return (image, data)
            }
            if FileHelpers.isLikelyAbsolutePath(preview), let image = NSImage(contentsOfFile: preview) {
                return (image, nil)
            }
            if let url = URL(string: preview), url.isFileURL, let image = NSImage(contentsOf: url) {
                return (image, nil)
            }
        }
        return (nil, nil)
    }

    private static func sniffMimeType(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if bytes.count >= 12, bytes[8...11] == [0x57, 0x45, 0x42, 0x50] { return "image/webp" }
        return nil
    }

    /// Pretty JSON, keys sorted, with long base64 picture data replaced by a
    /// size note so the text stays readable.
    private static func readableJSON(_ data: Data) -> String {
        guard var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(data: data, encoding: .utf8) ?? ""
        }
        if var image = object["image"] as? [String: Any] {
            for key in ["base64", "previewUrl"] {
                if let value = image[key] as? String, value.count > 200 {
                    let kb = max(1, value.count * 3 / 4 / 1024)
                    image[key] = "<embedded picture, \(kb) KB>"
                }
            }
            object["image"] = image
        }
        guard let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: pretty, encoding: .utf8)
        else { return String(data: data, encoding: .utf8) ?? "" }
        return text
    }
}
