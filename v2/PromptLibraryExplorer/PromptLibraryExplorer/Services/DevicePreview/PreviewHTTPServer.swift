import Foundation
import Network

/// The small HTTP/1.1 server behind Preview on Device: one request per
/// connection (`Connection: close`), byte ranges for files (Safari won't play
/// or seek a video without them) and long-lived event streams (Server-Sent
/// Events) that push "now showing" to the phone.
///
/// Local network only: the listener accepts local connections only, and every
/// connection whose address isn't a private / link-local one is dropped before
/// its request is read. What a request may see is decided by `route`.
final class PreviewHTTPServer: @unchecked Sendable {
    struct Request: Sendable {
        let method: String
        let path: String
        let query: [String: String]
        /// Lower-cased header names.
        let headers: [String: String]
        let body: Data
        let remoteAddress: String
    }

    enum Body: Sendable {
        case empty
        case data(Data, contentType: String)
        case file(URL, contentType: String)
        /// Keeps the connection open; events go out with `send(event:data:to:)`.
        case eventStream(UUID)
    }

    struct Response: Sendable {
        var status: Int
        var headers: [String: String] = [:]
        var body: Body = .empty

        static func text(_ status: Int, _ message: String) -> Response {
            Response(status: status, body: .data(Data(message.utf8), contentType: "text/plain; charset=utf-8"))
        }
    }

    /// Answers a request (on the server's queue; hop to the main actor inside).
    var route: (@Sendable (Request) async -> Response)?
    /// An event stream ended (the device went away or was disconnected).
    var onStreamClosed: (@Sendable (UUID) -> Void)?
    /// The listener failed after starting (the network went away).
    var onFailure: (@Sendable (String) -> Void)?

    private let queue = DispatchQueue(label: "com.artofficial.explorer.preview-server")
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var streams: [UUID: NWConnection] = [:]

    static let maxHeaderBytes = 16 * 1024
    static let maxBodyBytes = 64 * 1024
    static let fileChunkBytes = 512 * 1024

    deinit { listener?.cancel() }

    // MARK: Listening

    /// Starts listening on `preferredPort`, else any free port. Calls back on
    /// the main queue with the port, or nil when it couldn't listen.
    func start(preferredPort: UInt16, completion: @escaping @Sendable (UInt16?) -> Void) {
        queue.async {
            self.listen(on: NWEndpoint.Port(rawValue: preferredPort) ?? .any, fallback: true, completion: completion)
        }
    }

    private func listen(on port: NWEndpoint.Port, fallback: Bool, completion: @escaping @Sendable (UInt16?) -> Void) {
        let parameters = NWParameters.tcp
        parameters.acceptLocalOnly = true
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters, on: port) else {
            if fallback { listen(on: .any, fallback: false, completion: completion) } else { DispatchQueue.main.async { completion(nil) } }
            return
        }
        self.listener = listener
        var reported = false
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard !reported else { return }
                reported = true
                let port = listener.port?.rawValue
                DispatchQueue.main.async { completion(port) }
            case .failed(let error):
                listener.cancel()
                if !reported {
                    reported = true
                    self.listener = nil
                    if fallback {
                        self.listen(on: .any, fallback: false, completion: completion)
                    } else {
                        DispatchQueue.main.async { completion(nil) }
                    }
                } else {
                    self.onFailure?(error.localizedDescription)
                }
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.start(queue: queue)
    }

    /// Stops listening and drops every connection.
    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
            for connection in self.connections.values { connection.cancel() }
            self.connections.removeAll()
            self.streams.removeAll()
        }
    }

    // MARK: Event streams

    func send(event: String, data: String, to streamID: UUID) {
        queue.async {
            guard let connection = self.streams[streamID] else { return }
            connection.send(content: Self.eventFrame(event: event, data: data), completion: .contentProcessed { _ in })
        }
    }

    func broadcast(event: String, data: String) {
        queue.async {
            let frame = Self.eventFrame(event: event, data: data)
            for connection in self.streams.values {
                connection.send(content: frame, completion: .contentProcessed { _ in })
            }
        }
    }

    /// Sends a last event, then closes the stream.
    func close(stream streamID: UUID, finalEvent: String? = nil) {
        queue.async {
            guard let connection = self.streams.removeValue(forKey: streamID) else { return }
            if let finalEvent {
                connection.send(content: Self.eventFrame(event: finalEvent, data: "{}"), completion: .contentProcessed { _ in
                    connection.cancel()
                })
            } else {
                connection.cancel()
            }
        }
    }

    static func eventFrame(event: String, data: String) -> Data {
        let lines = data.split(separator: "\n", omittingEmptySubsequences: false).map { "data: \($0)" }.joined(separator: "\n")
        return Data("event: \(event)\n\(lines)\n\n".utf8)
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        guard let address = Self.remoteAddress(of: connection), Self.isLocalNetworkAddress(address) else {
            connection.cancel()
            return
        }
        let key = ObjectIdentifier(connection)
        connections[key] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.forget(connection)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receive(on: connection, buffer: Data(), address: address)
    }

    private func forget(_ connection: NWConnection) {
        connections.removeValue(forKey: ObjectIdentifier(connection))
        if let id = streams.first(where: { $0.value === connection })?.key {
            streams.removeValue(forKey: id)
            onStreamClosed?(id)
        }
    }

    private func receive(on connection: NWConnection, buffer: Data, address: String) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            switch Self.parse(buffer, remoteAddress: address) {
            case .complete(let request):
                self.respond(to: request, on: connection)
            case .incomplete where error == nil && !isComplete:
                self.receive(on: connection, buffer: buffer, address: address)
            case .incomplete, .invalid:
                self.write(.text(400, "Bad request"), for: nil, on: connection)
            }
        }
    }

    private func respond(to request: Request, on connection: NWConnection) {
        guard let route else {
            write(.text(503, "Not ready"), for: request, on: connection)
            return
        }
        Task {
            let response = await route(request)
            self.queue.async { self.write(response, for: request, on: connection) }
        }
    }

    // MARK: Writing

    private func write(_ response: Response, for request: Request?, on connection: NWConnection) {
        var headers = response.headers
        headers["Cache-Control"] = headers["Cache-Control"] ?? "no-store"
        headers["X-Content-Type-Options"] = "nosniff"
        headers["Referrer-Policy"] = "no-referrer"
        let isHead = request?.method == "HEAD"

        switch response.body {
        case .empty:
            headers["Content-Length"] = "0"
            finish(connection, head: Self.head(response.status, headers))
        case .data(let data, let contentType):
            headers["Content-Type"] = contentType
            headers["Content-Length"] = "\(data.count)"
            var out = Self.head(response.status, headers)
            if !isHead { out.append(data) }
            finish(connection, head: out)
        case .file(let url, let contentType):
            writeFile(url, contentType: contentType, headers: headers, request: request, on: connection)
        case .eventStream(let id):
            headers["Content-Type"] = "text/event-stream"
            headers["Connection"] = "keep-alive"
            headers["X-Accel-Buffering"] = "no"
            streams[id] = connection
            var head = Self.head(200, headers, close: false)
            head.append(Data(": connected\n\n".utf8))
            connection.send(content: head, completion: .contentProcessed { _ in })
        }
    }

    private func finish(_ connection: NWConnection, head: Data) {
        connection.send(content: head, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func writeFile(_ url: URL, contentType: String, headers: [String: String], request: Request?, on connection: NWConnection) {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        else {
            finish(connection, head: Self.head(404, ["Content-Length": "0"]))
            return
        }
        var headers = headers
        headers["Content-Type"] = contentType
        headers["Accept-Ranges"] = "bytes"
        var status = 200
        var range: ClosedRange<Int64> = 0...max(0, size - 1)
        if let header = request?.headers["range"] {
            guard let requested = Self.byteRange(header, size: size) else {
                headers["Content-Range"] = "bytes */\(size)"
                headers["Content-Length"] = "0"
                try? handle.close()
                finish(connection, head: Self.head(416, headers))
                return
            }
            range = requested
            status = 206
            headers["Content-Range"] = "bytes \(range.lowerBound)-\(range.upperBound)/\(size)"
        }
        let length = size == 0 ? 0 : range.upperBound - range.lowerBound + 1
        headers["Content-Length"] = "\(length)"
        let head = Self.head(status, headers)
        if request?.method == "HEAD" || length == 0 {
            try? handle.close()
            finish(connection, head: head)
            return
        }
        try? handle.seek(toOffset: UInt64(range.lowerBound))
        connection.send(content: head, completion: .contentProcessed { [weak self] error in
            guard error == nil else { try? handle.close(); connection.cancel(); return }
            self?.sendChunks(from: handle, remaining: length, on: connection)
        })
    }

    private func sendChunks(from handle: FileHandle, remaining: Int64, on connection: NWConnection) {
        guard remaining > 0 else {
            try? handle.close()
            connection.send(content: nil, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
            return
        }
        let count = Int(min(Int64(Self.fileChunkBytes), remaining))
        guard let chunk = try? handle.read(upToCount: count), !chunk.isEmpty else {
            try? handle.close()
            connection.cancel()
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard error == nil else { try? handle.close(); connection.cancel(); return }
            self?.sendChunks(from: handle, remaining: remaining - Int64(chunk.count), on: connection)
        })
    }

    static let reasons: [Int: String] = [
        200: "OK", 202: "Accepted", 204: "No Content", 206: "Partial Content", 400: "Bad Request", 403: "Forbidden",
        404: "Not Found", 405: "Method Not Allowed", 409: "Conflict", 410: "Gone", 416: "Range Not Satisfiable", 503: "Service Unavailable",
    ]

    static func head(_ status: Int, _ headers: [String: String], close: Bool = true) -> Data {
        var lines = ["HTTP/1.1 \(status) \(reasons[status] ?? "Status")"]
        var headers = headers
        if close { headers["Connection"] = "close" }
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) { lines.append("\(name): \(value)") }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    // MARK: Parsing (pure, tested)

    enum ParseResult {
        case complete(Request)
        case incomplete
        case invalid
    }

    static func parse(_ buffer: Data, remoteAddress: String) -> ParseResult {
        let separator = Data("\r\n\r\n".utf8)
        guard let end = buffer.range(of: separator) else {
            return buffer.count > maxHeaderBytes ? .invalid : .incomplete
        }
        guard let headText = String(data: buffer[..<end.lowerBound], encoding: .utf8) else { return .invalid }
        var lines = headText.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count == 3, requestLine[2].hasPrefix("HTTP/1.") else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        guard length >= 0, length <= maxBodyBytes else { return .invalid }
        let bodyStart = end.upperBound
        guard buffer.count - bodyStart >= length else { return .incomplete }
        let body = buffer.subdata(in: bodyStart..<(bodyStart + length))

        let target = String(requestLine[1])
        guard let components = URLComponents(string: target) else { return .invalid }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] { query[item.name] = item.value ?? "" }
        return .complete(Request(
            method: String(requestLine[0]).uppercased(),
            path: components.path.isEmpty ? "/" : components.path,
            query: query,
            headers: headers,
            body: body,
            remoteAddress: remoteAddress
        ))
    }

    /// `bytes=a-b`, `bytes=a-`, `bytes=-n` (one range). Nil when unsatisfiable.
    static func byteRange(_ header: String, size: Int64) -> ClosedRange<Int64>? {
        guard size > 0, header.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = header.dropFirst(6).split(separator: ",").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty {
            guard let suffix = Int64(parts[1]), suffix > 0 else { return nil }
            return max(0, size - suffix)...(size - 1)
        }
        guard let start = Int64(parts[0]), start < size else { return nil }
        let end = parts[1].isEmpty ? size - 1 : min(Int64(parts[1]) ?? -1, size - 1)
        guard end >= start else { return nil }
        return start...end
    }

    // MARK: Addresses (pure, tested)

    static func remoteAddress(of connection: NWConnection) -> String? {
        guard case .hostPort(let host, _) = connection.endpoint else { return nil }
        switch host {
        case .ipv4(let address): return "\(address)"
        case .ipv6(let address): return "\(address)"
        default: return nil
        }
    }

    /// Home / office network ranges only: 10/8, 172.16/12, 192.168/16,
    /// link-local, loopback, and the IPv6 equivalents (ULA, link-local).
    static func isLocalNetworkAddress(_ raw: String) -> Bool {
        var text = raw
        if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }   // IPv6 zone
        if text.lowercased().hasPrefix("::ffff:") { text = String(text.dropFirst(7)) }  // IPv4-mapped
        if let v4 = IPv4Address(text) {
            let b = [UInt8](v4.rawValue)
            switch (b[0], b[1]) {
            case (10, _), (127, _), (192, 168), (169, 254): return true
            case (172, let second) where (16...31).contains(second): return true
            default: return false
            }
        }
        if let v6 = IPv6Address(text) {
            let b = [UInt8](v6.rawValue)
            if v6 == IPv6Address.loopback { return true }
            if b[0] == 0xFE && (b[1] & 0xC0) == 0x80 { return true }   // fe80::/10
            if (b[0] & 0xFE) == 0xFC { return true }                   // fc00::/7
            return false
        }
        return false
    }
}
