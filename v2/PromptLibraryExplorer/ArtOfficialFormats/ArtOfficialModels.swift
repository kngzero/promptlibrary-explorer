import Foundation

/// Art Official model names, as app.artofficial.world shows them.
///
/// Generations, presets and .plib files carry a model as a tier id
/// (`standard_v2_1`), a provider model id (`gemini-nano-banana-2.1`) or a legacy
/// alias (`gemini-2.5-flash-image`). This resolves any of them to the model's
/// display name, the provider whose mark goes beside it, and, for a retired
/// model, the one that replaced it.
///
/// MIRRORS prompt-library/src/services/imageGenerationModels.ts (image models,
/// LEGACY_MODEL_ALIASES, retiredTo), src/services/videoGenerationService.ts
/// (VIDEO_MODELS) and src/services/audioGenerationService.ts. Update it when a
/// model is added, renamed or retired there.
public enum ArtOfficialModels {
    public enum Provider: String, Sendable {
        case google
        case byteDance
    }

    public enum Kind: String, Sendable {
        case image, video, audio
    }

    public struct Model: Equatable, Sendable {
        public let tier: String
        public let name: String
        public let providerModelID: String
        public let provider: Provider
        public let kind: Kind
        /// The tier that replaced this one, for a retired model.
        public let retiredTo: String?
    }

    public static let all: [Model] = [
        Model(tier: "standard", name: "Nano Banana 2 Lite", providerModelID: "gemini-3.1-flash-lite-image", provider: .google, kind: .image, retiredTo: nil),
        Model(tier: "standard_v2", name: "Nano Banana 2", providerModelID: "gemini-3.1-flash-image", provider: .google, kind: .image, retiredTo: "standard_v2_1"),
        Model(tier: "standard_v2_1", name: "Nano Banana 2.1", providerModelID: "gemini-nano-banana-2.1", provider: .google, kind: .image, retiredTo: nil),
        Model(tier: "pro", name: "Nano Banana Pro", providerModelID: "gemini-3-pro-image", provider: .google, kind: .image, retiredTo: nil),
        Model(tier: "seedream_5_5", name: "Seedream 5.5", providerModelID: "dola-seedream-5-5-261028", provider: .byteDance, kind: .image, retiredTo: nil),
        Model(tier: "seedream_5_pro", name: "Seedream 5 Pro", providerModelID: "bytedance/seedream-5-pro", provider: .byteDance, kind: .image, retiredTo: nil),
        Model(tier: "seedream_5_lite", name: "Seedream 5 Lite", providerModelID: "bytedance/seedream-5-lite", provider: .byteDance, kind: .image, retiredTo: nil),
        Model(tier: "seedream_45", name: "Seedream 4.5", providerModelID: "bytedance/seedream-4.5", provider: .byteDance, kind: .image, retiredTo: nil),
        Model(tier: "seedance_2_0", name: "Seedance 2.0", providerModelID: "seedance_2_0", provider: .byteDance, kind: .video, retiredTo: nil),
        Model(tier: "seedance_2_5", name: "Seedance 2.5", providerModelID: "seedance_2_5", provider: .byteDance, kind: .video, retiredTo: nil),
        Model(tier: "seedance_2_5_flash", name: "Seedance 2.5 flash", providerModelID: "seedance_2_5_flash", provider: .byteDance, kind: .video, retiredTo: nil),
        Model(tier: "omni_1_2_flash", name: "Gemini Omni 1.2 Flash", providerModelID: "omni_1_2_flash", provider: .google, kind: .video, retiredTo: nil),
        Model(tier: "seed_audio_1_5", name: "Seed Audio 1.5", providerModelID: "seed_audio_1_5", provider: .byteDance, kind: .audio, retiredTo: nil),
    ]

    /// Identifiers that no longer exist, mapped to the tier that replaced them.
    static let legacyAliases: [String: String] = [
        "gemini-2.5-flash-image": "standard",
        "gemini-2.5-flash-image-preview": "standard",
        "gemini-2.0-flash-preview-image-generation": "standard",
        "nano-banana": "standard",
        "nano_banana": "standard",
        "nano banana": "standard",
        "nano banana 1": "standard",
        "gemini-3.1-flash-image-preview": "standard_v2_1",
        "gemini-3-pro-image-preview": "pro",
        // Video rows from before Seedance 2.5 read `seedance_video` (= Seedance 2.0).
        "seedance_video": "seedance_2_0",
        "seedance": "seedance_2_0",
    ]

    private static let byTier: [String: Model] = Dictionary(uniqueKeysWithValues: all.map { ($0.tier, $0) })

    /// The model a stored value names, exactly as stored (a retired model stays itself).
    public static func model(for raw: String?) -> Model? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let model = byTier[raw] { return model }
        if let model = all.first(where: { $0.providerModelID == raw }) { return model }
        if let tier = legacyAliases[raw.lowercased()] { return byTier[tier] }
        // A display name written into an older file ("Nano Banana 2.1").
        return all.first { $0.name.caseInsensitiveCompare(raw) == .orderedSame }
    }

    /// The live model for a stored value: a retired model resolves to its replacement.
    public static func liveModel(for raw: String?) -> Model? {
        guard let model = model(for: raw) else { return nil }
        if let next = model.retiredTo, let replacement = byTier[next] { return replacement }
        return model
    }

    /// The name to show: the live model's, or the raw value when it isn't known.
    public static func displayName(for raw: String?) -> String? {
        if let model = liveModel(for: raw) { return model.name }
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// "Made with Nano Banana 2, now Nano Banana 2.1" for a retired model, else nil.
    public static func retirementNote(for raw: String?) -> String? {
        guard let model = model(for: raw), let live = liveModel(for: raw), live.tier != model.tier else { return nil }
        return "Made with \(model.name), now \(live.name)"
    }

    /// The live tier id for a stored value, or nil when it isn't an Art Official model.
    public static func normalizedTier(for raw: String?) -> String? {
        liveModel(for: raw)?.tier
    }
}
