import Foundation

// MARK: - Send to ComfyUI: text-to-image graphs (pure, unit-tested)
//
// Send to ComfyUI queues either the built-in graph below or the user's own
// API-format workflow with the file's prompt patched in. Everything here is
// pure: no network, no settings. ComfyUIClient does the requests and
// GeneratorJobModel runs the job.

/// One image listed in a `/history` entry's outputs.
struct ComfyOutputImage: Equatable, Sendable {
    var filename: String
    var subfolder: String
    /// "output" (SaveImage) or "temp" (PreviewImage).
    var type: String
}

/// Where a queued prompt stands, from `GET /history/{id}`.
enum ComfyHistoryState: Equatable, Sendable {
    /// Not in the history yet (queued or running).
    case pending
    case finished([ComfyOutputImage])
    case failed(String)
}

enum PromptComfyWorkflow {
    typealias Graph = PromptComfyGraph.Graph

    /// SaveImage's filename_prefix in the built-in graph.
    static let filenamePrefix = "PromptLibrary"
    static let defaultSize = 1024
    static let defaultSteps = 20
    static let defaultCFG = 7.0

    /// What goes into the graph. Nil leaves a custom workflow's own value
    /// (the built-in graph uses its defaults instead).
    struct Inputs: Equatable {
        var positive: String
        var negative: String = ""
        var width: Int?
        var height: Int?
        var seed: UInt64?
        var steps: Int?
        var cfg: Double?
    }

    /// The patched graph and the "node.input" locations that changed.
    struct PatchResult {
        var graph: Graph
        var positiveLocations: [String] = []
        var negativeLocations: [String] = []
        var sizeLocations: [String] = []
        var seedLocations: [String] = []
        var stepsLocations: [String] = []
        var cfgLocations: [String] = []
    }

    // MARK: Values

    /// Multiple of 8 within 64…8192 (what EmptyLatentImage accepts), nil when unknown.
    static func dimension(_ value: Int?) -> Int? {
        guard let value, value > 0 else { return nil }
        return (min(max(value, 64), 8192) / 8) * 8
    }

    static func steps(_ raw: String?) -> Int? {
        raw.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }.map { min(max($0, 1), 200) }
    }

    static func cfg(_ raw: String?) -> Double? {
        raw.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }.map { min(max($0, 0), 100) }
    }

    static func seed(_ raw: String?) -> UInt64? {
        raw.flatMap { UInt64($0.trimmingCharacters(in: .whitespaces)) }
    }

    // MARK: Built-in graph

    /// CheckpointLoaderSimple → CLIPTextEncode ×2 → EmptyLatentImage → KSampler
    /// → VAEDecode → SaveImage. Missing values use 1024², 20 steps, CFG 7 and a
    /// random seed.
    static func builtInGraph(checkpoint: String, inputs: Inputs) -> Graph {
        let width = dimension(inputs.width) ?? defaultSize
        let height = dimension(inputs.height) ?? defaultSize
        let seed = inputs.seed ?? PromptComfyGraph.randomSeed()
        func node(_ cls: String, _ inputs: [String: Any]) -> [String: Any] { ["class_type": cls, "inputs": inputs] }
        func link(_ id: String, _ slot: Int) -> [Any] { [id, slot] }
        return [
            "1": node("CheckpointLoaderSimple", ["ckpt_name": checkpoint]),
            "2": node("CLIPTextEncode", ["text": inputs.positive, "clip": link("1", 1)]),
            "3": node("CLIPTextEncode", ["text": inputs.negative, "clip": link("1", 1)]),
            "4": node("EmptyLatentImage", ["width": width, "height": height, "batch_size": 1]),
            "5": node("KSampler", [
                "seed": NSNumber(value: seed),
                "steps": inputs.steps ?? defaultSteps,
                "cfg": inputs.cfg ?? defaultCFG,
                "sampler_name": "euler",
                "scheduler": "normal",
                "denoise": 1,
                "model": link("1", 0),
                "positive": link("2", 0),
                "negative": link("3", 0),
                "latent_image": link("4", 0),
            ]),
            "6": node("VAEDecode", ["samples": link("5", 0), "vae": link("1", 2)]),
            "7": node("SaveImage", ["filename_prefix": filenamePrefix, "images": link("6", 0)]),
        ]
    }

    // MARK: Custom graph

    static let missingPositiveMessage = "This workflow has no prompt node to fill in. Send to ComfyUI expects a sampler (KSampler or SamplerCustom) whose positive input links to a text encoder with a text field (CLIPTextEncode or a variant). Re-export the workflow from ComfyUI with Export (API)."

    /// Puts `inputs` into a user's API-format graph: the texts of the encoders
    /// feeding every sampler's positive / negative input, width and height on
    /// Empty…Latent… nodes, the seed (`seed` / `noise_seed`, or the node
    /// linked into it) and steps / CFG on the samplers (or the scheduler /
    /// guider they link to). An empty negative leaves the workflow's own.
    /// Throws `invalidWorkflow` when no positive text node is found.
    static func patch(_ graph: Graph, with inputs: Inputs) throws -> PatchResult {
        let positiveTargets = PromptComfyGraph.conditioningTextTargets(in: graph, input: "positive")
        guard !positiveTargets.isEmpty else { throw GeneratorError.invalidWorkflow(missingPositiveMessage) }
        var result = PatchResult(graph: graph)
        var positiveKeys = Set<String>()
        for (node, key) in positiveTargets {
            PromptComfyGraph.set(inputs.positive, node: node, key: key, in: &result.graph)
            positiveKeys.insert("\(node).\(key)")
            result.positiveLocations.append("\(node).\(key)")
        }
        let negative = inputs.negative.trimmingCharacters(in: .whitespacesAndNewlines)
        if !negative.isEmpty {
            // A negative that comes from the positive encoder (e.g. ConditioningZeroOut) is left alone.
            for (node, key) in PromptComfyGraph.conditioningTextTargets(in: graph, input: "negative")
                where !positiveKeys.contains("\(node).\(key)")
            {
                PromptComfyGraph.set(inputs.negative, node: node, key: key, in: &result.graph)
                result.negativeLocations.append("\(node).\(key)")
            }
        }
        if let width = dimension(inputs.width), let height = dimension(inputs.height) {
            for id in PromptComfyGraph.sortedIDs(graph) {
                let cls = PromptComfyGraph.classType(graph, id)
                let i = PromptComfyGraph.inputs(graph, id)
                guard cls.hasPrefix("Empty"), cls.contains("Latent"), i["width"] is NSNumber, i["height"] is NSNumber else { continue }
                PromptComfyGraph.set(width, node: id, key: "width", in: &result.graph)
                PromptComfyGraph.set(height, node: id, key: "height", in: &result.graph)
                result.sizeLocations.append(id)
            }
        }
        if let seed = inputs.seed {
            for (node, key) in PromptComfyGraph.seedTargets(in: graph) {
                PromptComfyGraph.set(NSNumber(value: seed), node: node, key: key, in: &result.graph)
                result.seedLocations.append("\(node).\(key)")
            }
        }
        let samplers = PromptComfyGraph.allSamplerIDs(in: graph)
        if let steps = inputs.steps {
            result.stepsLocations = setNumber(steps, key: "steps", on: samplers, via: "sigmas", in: graph, result: &result.graph)
        }
        if let cfg = inputs.cfg {
            result.cfgLocations = setNumber(cfg, key: "cfg", on: samplers, via: "guider", in: graph, result: &result.graph)
        }
        return result
    }

    /// Sets a numeric `key` on each sampler that has it, else on the node its
    /// `via` input links to (BasicScheduler for steps, CFGGuider for CFG).
    private static func setNumber(_ value: Any, key: String, on samplers: [String], via: String, in graph: Graph, result: inout Graph) -> [String] {
        var locations: [String] = []
        for sampler in samplers {
            let i = PromptComfyGraph.inputs(graph, sampler)
            var node: String?
            if i[key] is NSNumber {
                node = sampler
            } else if let upstream = PromptComfyGraph.link(i[via]), PromptComfyGraph.inputs(graph, upstream)[key] is NSNumber {
                node = upstream
            }
            if let node, !locations.contains("\(node).\(key)") {
                PromptComfyGraph.set(value, node: node, key: key, in: &result)
                locations.append("\(node).\(key)")
            }
        }
        return locations
    }

    /// Checks a custom workflow before it's stored: an API graph (not a UI
    /// workflow) with a positive prompt node.
    static func validateCustom(_ json: String) throws {
        guard let graph = PromptComfyGraph.parse(json) else {
            if PromptComfyGraph.isUIWorkflow(json) {
                throw GeneratorError.invalidWorkflow("This is a ComfyUI UI workflow, not the API format. In ComfyUI open it and use Workflow ▸ Export (API), then choose that file.")
            }
            throw GeneratorError.invalidWorkflow("This isn't a ComfyUI API-format workflow (a JSON file of nodes with class_type and inputs).")
        }
        _ = try patch(graph, with: Inputs(positive: "test"))
    }

    // MARK: Server replies

    /// Checkpoint names from `/object_info/CheckpointLoaderSimple`. Reads both
    /// `ckpt_name: [[names…], {…}]` and the newer `["COMBO", {options: […]}]`.
    static func checkpointNames(from data: Data) -> [String]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let node = object["CheckpointLoaderSimple"] as? [String: Any],
              let input = node["input"] as? [String: Any],
              let required = input["required"] as? [String: Any],
              let spec = required["ckpt_name"] as? [Any], let first = spec.first
        else { return nil }
        if let names = first as? [String] { return names }
        if spec.count > 1, let options = (spec[1] as? [String: Any])?["options"] as? [String] { return options }
        return []
    }

    /// The state of `promptID` in a `/history/{id}` reply. Prefers "output"
    /// images (SaveImage); previews are used only when there are no others.
    static func historyState(from data: Data, promptID: String) -> ComfyHistoryState {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = object[promptID] as? [String: Any]
        else { return .pending }
        let status = entry["status"] as? [String: Any]
        let messages = status?["messages"] as? [[Any]] ?? []
        if (status?["status_str"] as? String) == "error" {
            for message in messages where (message.first as? String) == "execution_error" {
                let detail = message.count > 1 ? message[1] as? [String: Any] : nil
                let text = (detail?["exception_message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let node = detail?["node_type"] as? String
                let summary = [node, text.isEmpty ? nil : String(text.prefix(300))].compactMap { $0 }.joined(separator: ": ")
                return .failed(summary.isEmpty ? "the prompt failed" : summary)
            }
            if messages.contains(where: { ($0.first as? String) == "execution_interrupted" }) {
                return .failed("the prompt was interrupted")
            }
            return .failed("the prompt failed")
        }
        var images: [ComfyOutputImage] = []
        if let outputs = entry["outputs"] as? [String: Any] {
            let ids = outputs.keys.sorted { (Int($0) ?? .max, $0) < (Int($1) ?? .max, $1) }
            for id in ids {
                guard let list = (outputs[id] as? [String: Any])?["images"] as? [[String: Any]] else { continue }
                for item in list {
                    guard let name = item["filename"] as? String, !name.isEmpty else { continue }
                    images.append(ComfyOutputImage(
                        filename: name,
                        subfolder: item["subfolder"] as? String ?? "",
                        type: item["type"] as? String ?? "output"
                    ))
                }
            }
        }
        let saved = images.filter { $0.type == "output" }
        let chosen = saved.isEmpty ? images : saved
        let completed = status?["completed"] as? Bool ?? !images.isEmpty
        if !chosen.isEmpty { return .finished(chosen) }
        if completed {
            return .failed("the prompt finished without images. Does the workflow end in a SaveImage node?")
        }
        return .pending
    }

    /// File name stem for saved results: "<source> comfyui <seed>".
    static func outputBaseName(source: String, seed: UInt64?) -> String {
        let stem = (source as NSString).deletingPathExtension
        let base = stem.isEmpty ? "ComfyUI" : stem
        return seed.map { "\(base) comfyui \($0)" } ?? "\(base) comfyui"
    }
}
