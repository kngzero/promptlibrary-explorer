import Foundation

/// Raw JSON structure of a .plib (Prompt Library) file.
struct PlibFile: Codable {
    let prompt: String?
    let blindPrompt: String?
    let hint: String?
    let images: [String]?
    let referenceImages: [String]?
    let generationInfo: GenerationInfo?
    let analysis: PromptAnalysis?
    /// Web exports of blind generations: no prompt text, just the flag and the
    /// preset that keeps it (`blindPresetId`).
    var isBlind: Bool? = nil
    var blindPresetId: String? = nil
    var name: String? = nil
}
