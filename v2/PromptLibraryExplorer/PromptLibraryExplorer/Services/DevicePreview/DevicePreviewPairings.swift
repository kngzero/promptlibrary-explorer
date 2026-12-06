import CryptoKit
import Foundation

/// A phone kept on a Home Screen (canvas: "Keep on Home Screen"). Its icon
/// opens the preview with a lasting key while Preview on Device runs, so it
/// needn't scan a code. Only a hash of the key is stored on the Mac.
struct DevicePreviewPairing: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    let keyHash: String
    let pairedAt: Date
    var lastUsed: Date?
}

enum DevicePreviewPairings {
    static let defaultsKey = "devicePreview.pairings"
    /// The most devices that can stay paired at once.
    static let limit = 8

    static func load(from defaults: UserDefaults) -> [DevicePreviewPairing] {
        guard let data = defaults.data(forKey: defaultsKey) else { return [] }
        return (try? JSONDecoder().decode([DevicePreviewPairing].self, from: data)) ?? []
    }

    static func save(_ pairings: [DevicePreviewPairing], to defaults: UserDefaults) {
        if pairings.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
        } else if let data = try? JSONEncoder().encode(pairings) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    static func hash(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The pairing this key belongs to (hashes compared in constant time).
    static func match(_ key: String, in pairings: [DevicePreviewPairing]) -> DevicePreviewPairing? {
        guard key.count >= 16 else { return nil }
        let hashed = hash(key)
        var found: DevicePreviewPairing?
        for pairing in pairings where DevicePreviewService.keysMatch(hashed, pairing.keyHash) {
            found = pairing
        }
        return found
    }

    /// "iPhone", then "iPhone 2", "iPhone 3"… so Forget can tell them apart.
    static func uniqueName(_ base: String, among pairings: [DevicePreviewPairing]) -> String {
        let taken = Set(pairings.map(\.name))
        guard taken.contains(base) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    /// "Paired Dec 6 · last used Dec 8" (or "· connected").
    static func status(_ pairing: DevicePreviewPairing, connected: Bool, now: Date = Date()) -> String {
        let format = Date.FormatStyle().month(.abbreviated).day()
        var text = "Paired \(pairing.pairedAt.formatted(format))"
        if connected {
            text += " · connected"
        } else if let used = pairing.lastUsed {
            text += " · last used \(used.formatted(format))"
        }
        return text
    }
}
