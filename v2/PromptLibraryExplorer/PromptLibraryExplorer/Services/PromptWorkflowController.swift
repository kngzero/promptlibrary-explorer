import Foundation
import Observation

// MARK: - Requests (each presents one sheet; see Views/Prompts/PromptSheetsHost.swift)

struct PromptLineageRequest: Identifiable {
    let id = UUID()
    let title: String
    let paths: [String]
}

struct PromptBuilderRequest: Identifiable {
    let id = UUID()
    var draft: PromptDraft
    /// File the draft started from, for the header.
    var sourceName: String?
}

enum PromptStatisticsScope: String, CaseIterable, Identifiable {
    case folder
    case library

    var id: String { rawValue }

    var title: String {
        switch self {
        case .folder: return "This Folder"
        case .library: return "Whole Library"
        }
    }
}

struct PromptStatisticsRequest: Identifiable {
    let id = UUID()
    var scope: PromptStatisticsScope
}

/// What gets sent to a generator: a file's (or the builder's) prompt and parameters.
struct GeneratorSendRequest: Identifiable {
    let id = UUID()
    let action: GeneratorAction
    var sourcePath: String?
    var sourceName: String
    var prompt: String
    var negative: String
    var parameters: GenerationParameters
    var comfyGraphJSON: String?
    var comfyWorkflowJSON: String?
    /// Output folder when there's no source file (the builder): "ComfyUI Output" in the open folder.
    var fallbackOutputFolder: URL?
}

// MARK: - Controller

/// Owns the prompt-workflow sheets and the generator settings. Nothing here runs
/// on its own: every network request starts from a user action.
@MainActor @Observable
final class PromptWorkflowController {
    static let shared = PromptWorkflowController()

    var lineageRequest: PromptLineageRequest?
    var builderRequest: PromptBuilderRequest?
    var statisticsRequest: PromptStatisticsRequest?
    var generatorRequest: GeneratorSendRequest?

    let settings: GeneratorSettings
    @ObservationIgnored let transport: PromptHTTPTransport

    init(settings: GeneratorSettings? = nil, transport: PromptHTTPTransport = URLSessionPromptTransport()) {
        self.settings = settings ?? .shared
        self.transport = transport
    }

    /// True while one of this controller's sheets is up (menus disable, like other modals).
    var isPresenting: Bool {
        lineageRequest != nil || builderRequest != nil || statisticsRequest != nil || generatorRequest != nil
    }

    func comfyClient() -> ComfyUIClient { ComfyUIClient(baseURL: settings.comfyBaseURL, transport: transport) }

    func testConnection() async throws -> String {
        try await comfyClient().testConnection()
    }
}

// MARK: - Generator job (one Send to Generator sheet)

@MainActor @Observable
final class GeneratorJobModel {
    enum Phase: Equatable {
        case ready
        case running
        case finished
        case failed
    }

    /// The checkpoint list for the built-in workflow.
    enum CheckpointState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    /// How long Send to ComfyUI waits for images before giving up.
    nonisolated static let resultTimeout: TimeInterval = 15 * 60
    nonisolated static let pollInterval: Duration = .seconds(1)

    let request: GeneratorSendRequest
    private(set) var phase: Phase = .ready
    private(set) var status = ""
    /// 0…1 when progress is known (download of several images).
    private(set) var progress: Double?
    private(set) var errorMessage: String?
    private(set) var queuedPromptID: String?
    private(set) var savedURLs: [URL] = []

    // Options (both actions)
    var randomizeSeed: Bool
    var editedPrompt: String
    // Re-run in ComfyUI
    var editPrompt = false
    // Send to ComfyUI
    var editedNegative: String
    var width: Int
    var height: Int
    /// Shown and sent only when the file has them.
    var steps: Int?
    var cfg: Double?
    var outputFolder: URL?
    var selectedCheckpoint: String?
    private(set) var checkpoints: [String] = []
    private(set) var checkpointState: CheckpointState = .idle

    /// The current positive prompt of the ComfyUI graph, when it has one.
    let graphPrompt: String?
    /// The file has a UI workflow but no API graph.
    let hasOnlyUIWorkflow: Bool

    @ObservationIgnored private let controller: PromptWorkflowController
    @ObservationIgnored private var task: Task<Void, Never>?

    init(request: GeneratorSendRequest, controller: PromptWorkflowController? = nil) {
        let controller = controller ?? .shared
        self.request = request
        self.controller = controller
        let graph = request.comfyGraphJSON.flatMap(PromptComfyGraph.parse)
        graphPrompt = graph.flatMap(PromptComfyGraph.positivePrompt(in:))
        hasOnlyUIWorkflow = graph == nil && request.comfyWorkflowJSON != nil
        randomizeSeed = request.action == .sendPrompt
        editedPrompt = request.action == .rerunGraph ? (graphPrompt ?? request.prompt) : request.prompt
        editedNegative = request.negative
        width = PromptComfyWorkflow.dimension(request.parameters.width) ?? PromptComfyWorkflow.defaultSize
        height = PromptComfyWorkflow.dimension(request.parameters.height) ?? PromptComfyWorkflow.defaultSize
        steps = PromptComfyWorkflow.steps(request.parameters.steps)
        cfg = PromptComfyWorkflow.cfg(request.parameters.cfg)
        if let source = request.sourcePath {
            outputFolder = GeneratedImageFiles.defaultOutputFolder(forSource: URL(fileURLWithPath: source))
        } else {
            outputFolder = request.fallbackOutputFolder
        }
    }

    var settings: GeneratorSettings { controller.settings }
    var usesBuiltInWorkflow: Bool { settings.promptWorkflow == .builtIn }
    /// The file's own seed, when it has one.
    var fileSeed: UInt64? { PromptComfyWorkflow.seed(request.parameters.seed) }

    var canStart: Bool {
        guard phase != .running else { return false }
        switch request.action {
        case .rerunGraph:
            return request.comfyGraphJSON.flatMap(PromptComfyGraph.parse) != nil
        case .sendPrompt:
            guard outputFolder != nil, !editedPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            if usesBuiltInWorkflow { return selectedCheckpoint != nil }
            return settings.customWorkflowName != nil
        }
    }

    var serverDescription: String { controller.settings.comfyBaseURL }

    func start() {
        guard canStart else { return }
        phase = .running
        errorMessage = nil
        progress = nil
        savedURLs = []
        queuedPromptID = nil
        switch request.action {
        case .rerunGraph: startRerun()
        case .sendPrompt: startSend()
        }
    }

    func cancel() {
        guard phase == .running else { return }
        status = "Cancelling…"
        if request.action == .sendPrompt, let id = queuedPromptID {
            let client = controller.comfyClient()
            Task { await client.cancel(promptID: id) }
        }
        task?.cancel()
    }

    /// Stops waiting when the sheet closes (a running Send to ComfyUI prompt is cancelled too).
    func tearDown() {
        cancel()
    }

    // MARK: Re-run in ComfyUI

    private func startRerun() {
        guard let json = request.comfyGraphJSON, let graph = PromptComfyGraph.parse(json) else {
            fail(GeneratorError.noAPIGraph)
            return
        }
        let seed = randomizeSeed ? PromptComfyGraph.randomSeed() : nil
        let prompt = editPrompt ? editedPrompt : nil
        let edit = PromptComfyGraph.edit(graph, seed: seed, positivePrompt: prompt)
        if prompt != nil, edit.promptLocations.isEmpty {
            fail(GeneratorError.badResponse("couldn't find the text encoder feeding the sampler's positive input, so the prompt can't be replaced"))
            return
        }
        status = "Queuing in ComfyUI…"
        let client = controller.comfyClient()
        let edited = edit.graph
        task = Task { [weak self] in
            do {
                let id = try await client.queue(graph: edited)
                guard let self else { return }
                self.queuedPromptID = id
                var message = "Queued in ComfyUI · prompt \(id)"
                if let seed { message += " · seed \(seed)" }
                self.status = message
                self.phase = .finished
            } catch {
                self?.fail(error)
            }
        }
    }

    // MARK: Send to ComfyUI

    /// Reads the checkpoint list for the built-in workflow and picks the last
    /// used one (else the first).
    func loadCheckpoints() {
        guard request.action == .sendPrompt, usesBuiltInWorkflow, checkpointState != .loading else { return }
        checkpointState = .loading
        let client = controller.comfyClient()
        Task { [weak self] in
            do {
                let names = try await client.checkpoints()
                guard let self else { return }
                guard !names.isEmpty else { throw GeneratorError.noCheckpoints }
                self.checkpoints = names
                if let current = self.selectedCheckpoint, names.contains(current) {
                    // keep
                } else if let last = self.settings.lastCheckpoint, names.contains(last) {
                    self.selectedCheckpoint = last
                } else {
                    self.selectedCheckpoint = names[0]
                }
                self.checkpointState = .loaded
            } catch {
                guard let self else { return }
                self.checkpoints = []
                self.selectedCheckpoint = nil
                self.checkpointState = .failed(Self.message(for: error))
            }
        }
    }

    /// The inputs the graph gets, from the sheet's fields.
    func workflowInputs(seed: UInt64?) -> PromptComfyWorkflow.Inputs {
        PromptComfyWorkflow.Inputs(
            positive: editedPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
            negative: editedNegative.trimmingCharacters(in: .whitespacesAndNewlines),
            width: width,
            height: height,
            seed: seed,
            steps: steps,
            cfg: cfg
        )
    }

    private func startSend() {
        guard let folder = outputFolder else { return }
        let seed = randomizeSeed ? PromptComfyGraph.randomSeed() : fileSeed
        let inputs = workflowInputs(seed: seed)
        let graph: PromptComfyGraph.Graph
        do {
            if usesBuiltInWorkflow {
                guard let checkpoint = selectedCheckpoint else { throw GeneratorError.noCheckpoints }
                settings.lastCheckpoint = checkpoint
                graph = PromptComfyWorkflow.builtInGraph(checkpoint: checkpoint, inputs: inputs)
            } else {
                guard let json = settings.customWorkflowJSON() else { throw GeneratorError.noCustomWorkflow }
                guard let custom = PromptComfyGraph.parse(json) else {
                    throw GeneratorError.invalidWorkflow("The stored custom workflow isn't an API-format graph any more. Choose it again in Settings ▸ Generators.")
                }
                graph = try PromptComfyWorkflow.patch(custom, with: inputs).graph
            }
        } catch {
            fail(error)
            return
        }
        // The built-in graph picks a random seed itself when the file has none; name files by the one sent.
        let sentSeed = seed ?? PromptComfyGraph.seedTargets(in: graph).first.flatMap {
            (PromptComfyGraph.inputs(graph, $0.node)[$0.key] as? NSNumber)?.uint64Value
        }
        let baseName = PromptComfyWorkflow.outputBaseName(source: request.sourceName, seed: sentSeed)
        let client = controller.comfyClient()
        status = "Queuing in ComfyUI…"
        task = Task { [weak self] in
            do {
                let id = try await client.queue(graph: graph)
                self?.queuedPromptID = id
                if Task.isCancelled {
                    // Cancelled while the prompt was being queued: take it back out.
                    await client.cancel(promptID: id)
                    throw CancellationError()
                }
                let images = try await Self.waitForImages(client: client, promptID: id) { seconds in
                    self?.status = "Generating in ComfyUI… \(seconds) s"
                }
                try Task.checkCancellation()
                var data: [Data] = []
                for (index, image) in images.enumerated() {
                    self?.status = images.count == 1 ? "Downloading the image…" : "Downloading image \(index + 1) of \(images.count)…"
                    self?.progress = Double(index) / Double(images.count)
                    data.append(try await client.image(image))
                    try Task.checkCancellation()
                }
                let saved = try await Task.detached(priority: .userInitiated) {
                    try GeneratedImageFiles.save(images: data, to: folder, baseName: baseName)
                }.value
                guard let self else { return }
                self.savedURLs = saved
                self.progress = 1
                var message = saved.count == 1
                    ? "Saved \(saved[0].lastPathComponent) to \(folder.lastPathComponent)"
                    : "Saved \(saved.count) images to \(folder.lastPathComponent)"
                if let sentSeed { message += " · seed \(sentSeed)" }
                self.status = message
                self.phase = .finished
            } catch {
                self?.fail(error)
            }
        }
    }

    /// Polls `/history/{id}` about once a second until images appear, the
    /// prompt fails, or `resultTimeout` passes. A few failed polls in a row
    /// (ComfyUI restarting) are tolerated.
    private static func waitForImages(
        client: ComfyUIClient,
        promptID: String,
        tick: (Int) -> Void
    ) async throws -> [ComfyOutputImage] {
        let started = Date()
        var failures = 0
        while true {
            try Task.checkCancellation()
            let elapsed = Date().timeIntervalSince(started)
            if elapsed > resultTimeout { throw GeneratorError.timedOut(seconds: Int(resultTimeout)) }
            tick(Int(elapsed))
            do {
                switch try await client.history(promptID: promptID) {
                case .pending:
                    failures = 0
                case let .finished(images):
                    return images
                case let .failed(message):
                    throw GeneratorError.execution(message)
                }
            } catch let error as GeneratorError {
                switch error {
                case .unreachable, .http:
                    failures += 1
                    if failures >= 5 { throw error }
                default:
                    throw error
                }
            }
            do {
                try await Task.sleep(for: pollInterval)
            } catch {
                throw GeneratorError.cancelled
            }
        }
    }

    private static func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private func fail(_ error: Error) {
        if error is CancellationError || (error as? GeneratorError) == .cancelled {
            phase = .ready
            status = "Cancelled"
            progress = nil
            return
        }
        phase = .failed
        progress = nil
        errorMessage = Self.message(for: error)
        status = ""
    }
}
