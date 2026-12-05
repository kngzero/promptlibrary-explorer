import Foundation

// MARK: - Send to generator: transport, settings, ComfyUI client
//
// Network rules: requests go only to the base URL the user typed in
// Settings ▸ Generators, only when the user runs an action (never
// automatically), always with a timeout. Every request goes through
// `PromptHTTPTransport`, so tests use a mock and never touch the network.

protocol PromptHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionPromptTransport: PromptHTTPTransport {
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GeneratorError.badResponse("Not an HTTP response") }
        return (data, http)
    }
}

/// What a Send to Generator sheet does. Both go to the ComfyUI server in
/// Settings ▸ Generators.
enum GeneratorAction: String, CaseIterable, Identifiable, Sendable {
    /// Re-run in ComfyUI: queue the file's embedded API graph again.
    case rerunGraph
    /// Send to ComfyUI: queue a text-to-image workflow with the file's prompt,
    /// wait for it and save the images.
    case sendPrompt

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rerunGraph: return "Re-run in ComfyUI"
        case .sendPrompt: return "Send to ComfyUI"
        }
    }
}

enum GeneratorError: LocalizedError, Equatable {
    case invalidBaseURL(String)
    case http(status: Int, message: String)
    case unreachable(String)
    case badResponse(String)
    case noAPIGraph
    case cancelled
    /// `/object_info/CheckpointLoaderSimple` listed no checkpoints.
    case noCheckpoints
    /// A custom workflow is chosen but no file is stored.
    case noCustomWorkflow
    /// The workflow can't be used: not API format, or no node for the prompt (detail says which).
    case invalidWorkflow(String)
    /// ComfyUI ran the prompt and reported an error.
    case execution(String)
    /// No result within the wait limit.
    case timedOut(seconds: Int)

    var errorDescription: String? {
        switch self {
        case let .invalidBaseURL(url):
            return "“\(url)” isn't a valid http:// or https:// address. Check Settings ▸ Generators."
        case let .http(status, message):
            return message.isEmpty ? "The server answered with HTTP \(status)." : "HTTP \(status): \(message)"
        case let .unreachable(detail):
            return "Couldn't reach ComfyUI (\(detail)). Is it running at the address in Settings ▸ Generators?"
        case let .badResponse(detail):
            return "Unexpected response: \(detail)"
        case .noAPIGraph:
            return "This file has only a ComfyUI UI workflow, which can't be queued directly. Load it in ComfyUI (Copy Workflow JSON) and queue it there."
        case .cancelled:
            return "Cancelled."
        case .noCheckpoints:
            return "ComfyUI has no checkpoints. Put a model in ComfyUI's models/checkpoints folder, restart ComfyUI and try again."
        case .noCustomWorkflow:
            return "No custom workflow is stored. Choose one in Settings ▸ Generators ▸ ComfyUI, or switch to the built-in workflow."
        case let .invalidWorkflow(detail):
            return detail
        case let .execution(message):
            return "ComfyUI reported an error: \(message)"
        case let .timedOut(seconds):
            return "No images after \(seconds / 60) minutes. The prompt may still be running in ComfyUI; check its queue."
        }
    }
}

// MARK: - Settings

/// Which graph Send to ComfyUI queues.
enum ComfyPromptWorkflowChoice: String, CaseIterable, Identifiable, Sendable {
    case builtIn
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .builtIn: return "Built-in (basic text to image)"
        case .custom: return "Custom workflow (API format)…"
        }
    }
}

/// ComfyUI address and Send to ComfyUI options (Settings ▸ Generators).
/// UserDefaults and the support folder are injectable for tests.
@MainActor @Observable
final class GeneratorSettings {
    static let shared = GeneratorSettings()

    static let defaultComfyBaseURL = "http://127.0.0.1:8188"
    static let comfyURLKey = "generators.comfyUI.baseURL"
    static let workflowChoiceKey = "generators.comfyUI.promptWorkflow"
    static let customWorkflowNameKey = "generators.comfyUI.customWorkflowName"
    static let lastCheckpointKey = "generators.comfyUI.lastCheckpoint"
    /// The custom workflow is copied here (inside the app's support folder), so
    /// it keeps working if the original moves.
    static let customWorkflowFileName = "comfyui-prompt-workflow-api.json"

    var comfyBaseURL: String { didSet { defaults.set(comfyBaseURL, forKey: Self.comfyURLKey) } }
    var promptWorkflow: ComfyPromptWorkflowChoice {
        didSet { defaults.set(promptWorkflow.rawValue, forKey: Self.workflowChoiceKey) }
    }
    /// The original file name of the stored custom workflow (nil when none).
    private(set) var customWorkflowName: String? {
        didSet { defaults.set(customWorkflowName, forKey: Self.customWorkflowNameKey) }
    }
    /// The checkpoint last used by the built-in workflow.
    var lastCheckpoint: String? { didSet { defaults.set(lastCheckpoint, forKey: Self.lastCheckpointKey) } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let supportDirectory: URL?

    init(defaults: UserDefaults = .standard, supportDirectory: URL? = nil) {
        self.defaults = defaults
        self.supportDirectory = supportDirectory
        comfyBaseURL = defaults.string(forKey: Self.comfyURLKey) ?? Self.defaultComfyBaseURL
        promptWorkflow = defaults.string(forKey: Self.workflowChoiceKey).flatMap(ComfyPromptWorkflowChoice.init(rawValue:)) ?? .builtIn
        customWorkflowName = defaults.string(forKey: Self.customWorkflowNameKey)
        lastCheckpoint = defaults.string(forKey: Self.lastCheckpointKey)
    }

    private var customWorkflowURL: URL {
        (supportDirectory ?? CollectionServiceStorage.directoryURL).appendingPathComponent(Self.customWorkflowFileName)
    }

    /// The stored custom workflow's JSON, when there is one.
    func customWorkflowJSON() -> String? {
        guard customWorkflowName != nil, let data = try? Data(contentsOf: customWorkflowURL) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Checks `url` is an API-format graph with a prompt node, copies it into
    /// the support folder and selects it. Throws a readable error otherwise.
    func importCustomWorkflow(from url: URL) throws {
        let data = try Data(contentsOf: url)
        guard let json = String(data: data, encoding: .utf8) else {
            throw GeneratorError.badResponse("\(url.lastPathComponent) isn't a text file")
        }
        try PromptComfyWorkflow.validateCustom(json)
        let destination = customWorkflowURL
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: .atomic)
        customWorkflowName = url.lastPathComponent
        promptWorkflow = .custom
    }

    /// Deletes the stored custom workflow and goes back to the built-in one.
    func removeCustomWorkflow() {
        try? FileManager.default.removeItem(at: customWorkflowURL)
        customWorkflowName = nil
        promptWorkflow = .builtIn
    }
}

enum GeneratorEndpoint {
    /// `base` + `path`, where base must be an http(s) URL with a host.
    static func url(base: String, path: String, query: [URLQueryItem] = []) throws -> URL {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { throw GeneratorError.invalidBaseURL(trimmed) }
        var basePath = components.path
        while basePath.hasSuffix("/") { basePath.removeLast() }
        components.path = basePath + (path.hasPrefix("/") ? path : "/" + path)
        components.queryItems = query.isEmpty ? nil : query
        components.fragment = nil
        guard let url = components.url else { throw GeneratorError.invalidBaseURL(trimmed) }
        return url
    }
}

/// Shared request plumbing: JSON bodies, timeouts, status checks, readable errors.
struct GeneratorHTTP: Sendable {
    let baseURL: String
    let transport: PromptHTTPTransport

    func request(_ method: String, _ path: String, query: [URLQueryItem] = [], json: Data? = nil, timeout: TimeInterval) throws -> URLRequest {
        var request = URLRequest(url: try GeneratorEndpoint.url(base: baseURL, path: path, query: query))
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let json {
            request.httpBody = json
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch is CancellationError {
            throw GeneratorError.cancelled
        } catch let error as URLError where error.code == .cancelled {
            throw GeneratorError.cancelled
        } catch let error as URLError {
            throw GeneratorError.unreachable(error.localizedDescription)
        } catch let error as GeneratorError {
            throw error
        } catch {
            throw GeneratorError.unreachable(error.localizedDescription)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw GeneratorError.http(status: response.statusCode, message: Self.errorMessage(from: data))
        }
        return data
    }

    /// A short message from a JSON error body (`error.message`, `detail`, `error`) or plain text.
    static func errorMessage(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String {
                var text = message
                if let details = error["details"] as? String, !details.isEmpty { text += " — " + details }
                return String(text.prefix(300))
            }
            for key in ["detail", "error", "errors", "message"] {
                if let message = object[key] as? String { return String(message.prefix(300)) }
            }
        }
        return String((String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
    }
}

// MARK: - ComfyUI

struct ComfyUIClient: Sendable {
    let http: GeneratorHTTP

    init(baseURL: String, transport: PromptHTTPTransport = URLSessionPromptTransport()) {
        http = GeneratorHTTP(baseURL: baseURL, transport: transport)
    }

    /// `GET /system_stats`; returns a one-line description of the server.
    func testConnection() async throws -> String {
        let data = try await http.send(try http.request("GET", "/system_stats", timeout: 5))
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GeneratorError.badResponse("/system_stats didn't return JSON — is this a ComfyUI server?")
        }
        let system = object["system"] as? [String: Any]
        let version = system?["comfyui_version"] as? String
        let devices = (object["devices"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        var text = "Connected to ComfyUI"
        if let version { text += " \(version)" }
        if let device = devices.first { text += " · \(device)" }
        return text
    }

    /// `POST /prompt`; returns the queued prompt id.
    func queue(graph: PromptComfyGraph.Graph, clientID: String = UUID().uuidString) async throws -> String {
        let body = try PromptComfyGraph.requestBody(graph: graph, clientID: clientID)
        let data = try await http.send(try http.request("POST", "/prompt", json: body, timeout: 30))
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GeneratorError.badResponse("/prompt didn't return JSON")
        }
        if let errors = object["node_errors"] as? [String: Any], !errors.isEmpty {
            throw GeneratorError.http(status: 400, message: "ComfyUI rejected nodes \(errors.keys.sorted().joined(separator: ", "))")
        }
        guard let id = object["prompt_id"] as? String else {
            throw GeneratorError.badResponse("no prompt_id in the reply")
        }
        return id
    }

    /// `GET /object_info/CheckpointLoaderSimple`; the checkpoint names ComfyUI offers.
    func checkpoints() async throws -> [String] {
        let data = try await http.send(try http.request("GET", "/object_info/CheckpointLoaderSimple", timeout: 10))
        guard let names = PromptComfyWorkflow.checkpointNames(from: data) else {
            throw GeneratorError.badResponse("/object_info didn't list CheckpointLoaderSimple — is this a ComfyUI server?")
        }
        return names
    }

    /// `GET /history/{id}`: pending until ComfyUI has finished (or failed) the prompt.
    func history(promptID: String) async throws -> ComfyHistoryState {
        let path = "/history/" + (promptID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? promptID)
        let data = try await http.send(try http.request("GET", path, timeout: 10))
        return PromptComfyWorkflow.historyState(from: data, promptID: promptID)
    }

    /// `GET /view?filename=&subfolder=&type=`: the bytes of one output image.
    func image(_ output: ComfyOutputImage) async throws -> Data {
        var request = try http.request("GET", "/view", query: [
            URLQueryItem(name: "filename", value: output.filename),
            URLQueryItem(name: "subfolder", value: output.subfolder),
            URLQueryItem(name: "type", value: output.type),
        ], timeout: 60)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        let data = try await http.send(request)
        guard !data.isEmpty else { throw GeneratorError.badResponse("ComfyUI sent an empty file for \(output.filename)") }
        return data
    }

    /// Cancels `promptID`: drops it from the queue if it hasn't started
    /// (`POST /queue`), then `POST /interrupt` (newer ComfyUI only interrupts
    /// when that prompt is the one running).
    func cancel(promptID: String) async {
        if let body = try? JSONSerialization.data(withJSONObject: ["delete": [promptID]]),
           let request = try? http.request("POST", "/queue", json: body, timeout: 5)
        {
            _ = try? await http.send(request)
        }
        if let body = try? JSONSerialization.data(withJSONObject: ["prompt_id": promptID]),
           let request = try? http.request("POST", "/interrupt", json: body, timeout: 5)
        {
            _ = try? await http.send(request)
        }
    }
}

// MARK: - Saving generated images

/// Output folder, collision-free names and writing images. Shared by Send to
/// ComfyUI and the online library saver.
enum GeneratedImageFiles {
    static let outputFolderName = "ComfyUI Output"

    /// Default output folder: "ComfyUI Output" beside the source file.
    static func defaultOutputFolder(forSource source: URL) -> URL {
        source.deletingLastPathComponent().appendingPathComponent(outputFolderName, isDirectory: true)
    }

    /// `<base>.<ext>`, or `<base> 2.<ext>`, `<base> 3.<ext>`… — never an existing file.
    static func uniqueURL(in folder: URL, baseName: String, pathExtension: String, fileManager: FileManager = .default) -> URL {
        let safe = baseName.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        var candidate = folder.appendingPathComponent(safe).appendingPathExtension(pathExtension)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(safe) \(counter)").appendingPathExtension(pathExtension)
            counter += 1
        }
        return candidate
    }

    /// Writes each image into `folder` (created if needed) without overwriting anything.
    static func save(images: [Data], to folder: URL, baseName: String, fileManager: FileManager = .default) throws -> [URL] {
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var saved: [URL] = []
        for image in images {
            let ext = image.starts(with: [0xFF, 0xD8]) ? "jpg" : (image.starts(with: Array("RIFF".utf8)) ? "webp" : "png")
            let url = uniqueURL(in: folder, baseName: baseName, pathExtension: ext, fileManager: fileManager)
            // withoutOverwriting: a file that appeared since the check is never replaced.
            try image.write(to: url, options: [.withoutOverwriting])
            saved.append(url)
        }
        return saved
    }
}
