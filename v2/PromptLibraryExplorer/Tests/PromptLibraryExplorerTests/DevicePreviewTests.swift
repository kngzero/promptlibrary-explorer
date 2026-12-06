import AppKit
import XCTest
@testable import PromptLibraryExplorer

// Preview on Device (Services/DevicePreview): request parsing, byte ranges,
// the local-network and key checks, the item JSON, and the real server
// answering over loopback (ranges included).

@MainActor
final class DevicePreviewTests: XCTestCase {
    // MARK: Parsing

    func testParsesARequestWithQueryHeadersAndBody() throws {
        let raw = "POST /report?k=abc&d=dev1 HTTP/1.1\r\nHost: 192.168.1.20:8765\r\nContent-Length: 11\r\nRange: bytes=0-\r\n\r\n{\"id\":\"x\"}!"
        guard case .complete(let request) = PreviewHTTPServer.parse(Data(raw.utf8), remoteAddress: "192.168.1.34") else {
            return XCTFail("expected a complete request")
        }
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/report")
        XCTAssertEqual(request.query["k"], "abc")
        XCTAssertEqual(request.query["d"], "dev1")
        XCTAssertEqual(request.headers["host"], "192.168.1.20:8765")
        XCTAssertEqual(request.headers["range"], "bytes=0-")
        XCTAssertEqual(request.body.count, 11)
        XCTAssertEqual(request.remoteAddress, "192.168.1.34")
    }

    func testIncompleteAndInvalidRequests() {
        if case .incomplete = PreviewHTTPServer.parse(Data("GET / HTTP/1.1\r\nHost: x".utf8), remoteAddress: "10.0.0.2") {} else { XCTFail("headers not finished") }
        if case .incomplete = PreviewHTTPServer.parse(Data("POST / HTTP/1.1\r\nContent-Length: 10\r\n\r\nabc".utf8), remoteAddress: "10.0.0.2") {} else { XCTFail("body not finished") }
        if case .invalid = PreviewHTTPServer.parse(Data("NONSENSE\r\n\r\n".utf8), remoteAddress: "10.0.0.2") {} else { XCTFail("bad request line") }
        if case .invalid = PreviewHTTPServer.parse(Data("POST / HTTP/1.1\r\nContent-Length: 999999\r\n\r\n".utf8), remoteAddress: "10.0.0.2") {} else { XCTFail("body too large") }
        let huge = Data(repeating: 0x41, count: PreviewHTTPServer.maxHeaderBytes + 1)
        if case .invalid = PreviewHTTPServer.parse(huge, remoteAddress: "10.0.0.2") {} else { XCTFail("headers too large") }
    }

    func testByteRanges() {
        XCTAssertEqual(PreviewHTTPServer.byteRange("bytes=0-1", size: 100), 0...1)
        XCTAssertEqual(PreviewHTTPServer.byteRange("bytes=10-", size: 100), 10...99)
        XCTAssertEqual(PreviewHTTPServer.byteRange("bytes=-20", size: 100), 80...99)
        XCTAssertEqual(PreviewHTTPServer.byteRange("bytes=90-500", size: 100), 90...99)
        XCTAssertNil(PreviewHTTPServer.byteRange("bytes=100-", size: 100))
        XCTAssertNil(PreviewHTTPServer.byteRange("bytes=5-2", size: 100))
        XCTAssertNil(PreviewHTTPServer.byteRange("items=0-1", size: 100))
        XCTAssertNil(PreviewHTTPServer.byteRange("bytes=0-1", size: 0))
    }

    // MARK: Safety

    func testOnlyLocalNetworkAddressesAreAccepted() {
        for address in ["192.168.1.34", "10.0.0.5", "172.16.4.2", "172.31.255.1", "169.254.3.3", "127.0.0.1",
                        "fe80::1%en0", "fd12:3456::1", "::1", "::ffff:192.168.0.9"] {
            XCTAssertTrue(PreviewHTTPServer.isLocalNetworkAddress(address), address)
        }
        for address in ["8.8.8.8", "172.32.0.1", "100.64.0.1", "2001:4860::8888", "::ffff:8.8.8.8", "example.com", ""] {
            XCTAssertFalse(PreviewHTTPServer.isLocalNetworkAddress(address), address)
        }
    }

    func testKeysAndHosts() {
        let token = DevicePreviewService.randomToken()
        XCTAssertEqual(token.count, 32)
        XCTAssertFalse(token.contains("+") || token.contains("/") || token.contains("="))
        XCTAssertNotEqual(token, DevicePreviewService.randomToken())
        XCTAssertTrue(DevicePreviewService.keysMatch(token, token))
        XCTAssertFalse(DevicePreviewService.keysMatch(String(token.dropLast()) + "x", token))
        XCTAssertFalse(DevicePreviewService.keysMatch("", ""), "an empty key never matches")

        XCTAssertTrue(DevicePreviewService.isAllowedHost("192.168.1.20:8765"))
        XCTAssertTrue(DevicePreviewService.isAllowedHost("[fe80::1]:8765"))
        XCTAssertTrue(DevicePreviewService.isAllowedHost("localhost:8765"))
        XCTAssertFalse(DevicePreviewService.isAllowedHost("evil.example.com:8765"), "a name could be a rebinding attack")
        XCTAssertFalse(DevicePreviewService.isAllowedHost(nil))
    }

    func testPageURLAndDisplayAddressKeepTheKeyOutOfTheLabel() throws {
        let url = try XCTUnwrap(DevicePreviewService.pageURL(host: "192.168.1.20", port: 8765, token: "abc"))
        XCTAssertEqual(url.absoluteString, "http://192.168.1.20:8765/?k=abc")
        XCTAssertEqual(DevicePreviewSheet.displayAddress(url), "http://192.168.1.20:8765")
        XCTAssertNotNil(QRCodeImage.make(url.absoluteString))
    }

    func testDeviceNames() {
        XCTAssertEqual(DevicePreviewService.deviceName(userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Safari"), "iPhone")
        XCTAssertEqual(DevicePreviewService.deviceName(userAgent: "Mozilla/5.0 (Linux; Android 14; Pixel 8) Mobile Safari"), "Android phone")
        XCTAssertEqual(DevicePreviewService.deviceName(userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Version/18.0 Safari/605.1.15"), "iPad")
        XCTAssertEqual(DevicePreviewService.deviceName(userAgent: nil), "Browser")
    }

    // MARK: Items

    func testPairingsStoreOnlyAHashAndMatchTheirKey() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "plx-pairings-\(UUID().uuidString)"))
        let key = DevicePreviewService.randomToken() + DevicePreviewService.randomToken()
        let pairing = DevicePreviewPairing(id: UUID(), name: "iPhone", keyHash: DevicePreviewPairings.hash(key), pairedAt: Date(), lastUsed: nil)
        DevicePreviewPairings.save([pairing], to: defaults)
        let loaded = DevicePreviewPairings.load(from: defaults)
        XCTAssertEqual(loaded, [pairing])
        let stored = String(data: try XCTUnwrap(defaults.data(forKey: DevicePreviewPairings.defaultsKey)), encoding: .utf8) ?? ""
        XCTAssertFalse(stored.contains(key), "the key itself never lands on disk")
        XCTAssertEqual(DevicePreviewPairings.match(key, in: loaded)?.id, pairing.id)
        XCTAssertNil(DevicePreviewPairings.match(String(key.dropLast()) + "x", in: loaded))
        XCTAssertNil(DevicePreviewPairings.match("", in: loaded))
        XCTAssertEqual(DevicePreviewPairings.uniqueName("iPhone", among: loaded), "iPhone 2")
        XCTAssertEqual(DevicePreviewPairings.uniqueName("iPad", among: loaded), "iPad")
        XCTAssertTrue(DevicePreviewPairings.status(pairing, connected: true).hasSuffix("· connected"))
        DevicePreviewPairings.save([], to: defaults)
        XCTAssertNil(defaults.data(forKey: DevicePreviewPairings.defaultsKey))
    }

    func testManifestOpensFullScreenAtThePairedAddress() throws {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: DevicePreviewService.manifest(pairKey: "abc_DEF-123")) as? [String: Any])
        XCTAssertEqual(json["start_url"] as? String, "/?p=abc_DEF-123")
        XCTAssertEqual(json["display"] as? String, "fullscreen")
    }

    func testPageOffersFullScreenAndHomeScreen() {
        let html = DevicePreviewPage.html
        XCTAssertTrue(html.contains("apple-mobile-web-app-capable"))
        XCTAssertTrue(html.contains("id=\"fsBtn\""))
        XCTAssertTrue(html.contains("id=\"homeBtn\""))
        XCTAssertTrue(html.contains("webkitEnterFullscreen"))
    }

    func testItemJSONCarriesTheKeyedSourceAndPosition() throws {
        let item = DevicePreviewItem(id: "abc123", kind: .image, name: "orchid.png", facts: "2048 × 2560", mimeType: "image/jpeg", data: Data([1]), fileURL: nil)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(item.eventJSON(index: 2, count: 16).utf8)) as? [String: Any])
        XCTAssertEqual(json["src"] as? String, "/media/abc123", "the page adds its own key")
        XCTAssertEqual(json["index"] as? Int, 3)
        XCTAssertEqual(json["count"] as? Int, 16)
        let none = DevicePreviewItem(id: "x", kind: .none, name: "Folder", facts: "", mimeType: nil, data: nil, fileURL: nil)
        XCTAssertFalse(none.eventJSON(index: nil, count: nil).contains("src"))
    }

    func testPreparesPicturesVideoAndUnplayableFormats() throws {
        let dir = try AOFixtures.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = dir.appendingPathComponent("big.png")
        try AOFixtures.png(width: 3000, height: 1500).write(to: png)
        let picture = DevicePreviewMedia.prepare(DevicePreviewTarget(url: png))
        XCTAssertEqual(picture.kind, .image)
        XCTAssertEqual(picture.mimeType, "image/jpeg")
        XCTAssertEqual(picture.facts, "2560 × 1280", "pictures are sent display-sized")

        let mp4 = dir.appendingPathComponent("clip.mp4")
        try Data([0, 0, 0, 24]).write(to: mp4)
        let video = DevicePreviewMedia.prepare(DevicePreviewTarget(url: mp4))
        XCTAssertEqual(video.kind, .video)
        XCTAssertEqual(video.fileURL, mp4)

        let webm = dir.appendingPathComponent("clip.mkv")
        try Data([0]).write(to: webm)
        XCTAssertEqual(DevicePreviewMedia.prepare(DevicePreviewTarget(url: webm)).kind, .unsupported)

        XCTAssertEqual(DevicePreviewMedia.prepare(DevicePreviewTarget(url: dir)).kind, .none)
        XCTAssertNotEqual(DevicePreviewMedia.itemID(for: DevicePreviewTarget(url: png)),
                          DevicePreviewMedia.itemID(for: DevicePreviewTarget(url: png, variant: "1")))
    }

    // MARK: The real server, over loopback

    func testServerAnswersFilesWithRangesAndStreamsEvents() throws {
        let dir = try AOFixtures.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("clip.mp4")
        let bytes = Data((0..<2_000_000).map { UInt8($0 % 251) })
        try bytes.write(to: file)

        let server = PreviewHTTPServer()
        let streamID = UUID()
        server.route = { request in
            switch request.path {
            case "/file": return PreviewHTTPServer.Response(status: 200, body: .file(file, contentType: "video/mp4"))
            case "/events": return PreviewHTTPServer.Response(status: 200, body: .eventStream(streamID))
            default: return .text(404, "Not found")
            }
        }
        let started = expectation(description: "listening")
        var port: UInt16 = 0
        server.start(preferredPort: 0) { p in
            port = p ?? 0
            started.fulfill()
        }
        wait(for: [started], timeout: 5)
        XCTAssertGreaterThan(port, 0)
        defer { server.stop() }

        let session = URLSession(configuration: .ephemeral)
        func fetch(_ path: String, range: String? = nil) throws -> (Int, [AnyHashable: Any], Data) {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            if let range { request.setValue(range, forHTTPHeaderField: "Range") }
            let done = expectation(description: path)
            var result: (Int, [AnyHashable: Any], Data) = (0, [:], Data())
            session.dataTask(with: request) { data, response, _ in
                let http = response as? HTTPURLResponse
                result = (http?.statusCode ?? 0, http?.allHeaderFields ?? [:], data ?? Data())
                done.fulfill()
            }.resume()
            wait(for: [done], timeout: 10)
            return result
        }

        let whole = try fetch("/file")
        XCTAssertEqual(whole.0, 200)
        XCTAssertEqual(whole.2, bytes, "the whole file arrives in chunks")

        let part = try fetch("/file", range: "bytes=1000-1999")
        XCTAssertEqual(part.0, 206)
        XCTAssertEqual(part.2, bytes.subdata(in: 1000..<2000))
        XCTAssertEqual(part.1["Content-Range"] as? String, "bytes 1000-1999/2000000")

        XCTAssertEqual(try fetch("/file", range: "bytes=5000000-").0, 416)
        XCTAssertEqual(try fetch("/nope").0, 404)

        // An event stream stays open and receives what's sent to it.
        let received = expectation(description: "event")
        let delegate = StreamCollector { text in
            if text.contains("event: item") && text.contains("data: {\"id\":1}") { received.fulfill() }
        }
        let streamSession = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        streamSession.dataTask(with: URL(string: "http://127.0.0.1:\(port)/events")!).resume()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
            server.send(event: "item", data: "{\"id\":1}", to: streamID)
        }
        wait(for: [received], timeout: 5)
        streamSession.invalidateAndCancel()
    }
}

@MainActor
final class DevicePreviewSessionTests: XCTestCase {
    /// The whole session over loopback: the key gate, the page, a device
    /// joining, "now showing" arriving, the media, then Stop retiring the key.
    func testSessionGatesOnTheKeyAndPushesWhatExplorerShows() throws {
        guard DevicePreviewService.localNetworkAddress() != nil else { throw XCTSkip("No local network on this machine") }
        let dir = try AOFixtures.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = dir.appendingPathComponent("orchid.png")
        try AOFixtures.png(width: 64, height: 48).write(to: png)

        let service = DevicePreviewService.shared
        let suite = "plx-session-\(UUID().uuidString)"
        service.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite); service.defaults = .standard }
        service.targetProvider = { DevicePreviewTarget(url: png, index: 0, count: 1) }
        service.start()
        let running = expectation(description: "running")
        func poll() {
            if service.phase == .running { running.fulfill() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: poll) }
        }
        poll()
        wait(for: [running], timeout: 5)
        defer { service.stop(); service.targetProvider = nil }

        let address = try XCTUnwrap(service.address)
        let port = try XCTUnwrap(address.port)
        let key = try XCTUnwrap(URLComponents(url: address, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "k" })?.value)
        let base = "http://127.0.0.1:\(port)"
        let session = URLSession(configuration: .ephemeral)

        func get(_ path: String) -> (Int, Data) {
            let done = expectation(description: path)
            var result = (0, Data())
            session.dataTask(with: URL(string: base + path)!) { data, response, _ in
                result = ((response as? HTTPURLResponse)?.statusCode ?? 0, data ?? Data())
                done.fulfill()
            }.resume()
            wait(for: [done], timeout: 10)
            return result
        }

        XCTAssertEqual(get("/").0, 410, "no key, no page")
        XCTAssertEqual(get("/?k=wrong").0, 410)
        XCTAssertEqual(get("/media/anything?k=wrong").0, 403)
        let page = get("/?k=\(key)")
        XCTAssertEqual(page.0, 200)
        XCTAssertTrue(String(data: page.1, encoding: .utf8)?.contains("PromptLibrary Explorer") == true)

        // A device joins and receives what Explorer shows.
        var src: String?
        let received = expectation(description: "item")
        let collector = StreamCollector { text in
            guard src == nil, let range = text.range(of: "\"src\":\""), let end = text[range.upperBound...].firstIndex(of: "\"") else { return }
            src = String(text[range.upperBound..<end])
            received.fulfill()
        }
        let stream = URLSession(configuration: .ephemeral, delegate: collector, delegateQueue: nil)
        stream.dataTask(with: URL(string: "\(base)/events?k=\(key)&d=test-device")!).resume()
        wait(for: [received], timeout: 10)
        XCTAssertEqual(service.devices.count, 1)

        let mediaPath = try XCTUnwrap(src).replacingOccurrences(of: "\\/", with: "/")
        XCTAssertEqual(get(mediaPath).0, 403, "media needs the page's key")
        let media = get(mediaPath + "?k=\(key)&d=test-device")
        XCTAssertEqual(media.0, 200)
        XCTAssertEqual(Array(media.1.prefix(3)), [0xFF, 0xD8, 0xFF], "a JPEG made for the phone")

        func post(_ path: String) -> Int {
            let done = expectation(description: path)
            var status = 0
            var request = URLRequest(url: URL(string: base + path)!)
            request.httpMethod = "POST"
            request.httpBody = Data("{}".utf8)
            session.dataTask(with: request) { _, response, _ in
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
                done.fulfill()
            }.resume()
            wait(for: [done], timeout: 10)
            return status
        }

        // Keep on Home Screen: ask, Keep Paired, the lasting key arrives on the stream.
        XCTAssertEqual(post("/pair?k=\(key)&d=nobody"), 409, "only a connected device can ask")
        XCTAssertEqual(post("/pair?k=\(key)&d=test-device"), 202)
        XCTAssertEqual(service.pendingPairing?.deviceKey, "test-device")
        var pairKey: String?
        let pairedEvent = expectation(description: "paired")
        collector.onText = { text in
            guard pairKey == nil, let range = text.range(of: "\"key\":\""), let end = text[range.upperBound...].firstIndex(of: "\"") else { return }
            pairKey = String(text[range.upperBound..<end])
            pairedEvent.fulfill()
        }
        service.approvePairing()
        wait(for: [pairedEvent], timeout: 10)
        let lasting = try XCTUnwrap(pairKey)
        XCTAssertEqual(service.pairings.count, 1)
        XCTAssertNotNil(service.devices.first?.pairingID)
        XCTAssertEqual(get("/?p=\(lasting)").0, 200, "the Home Screen address opens the page")
        let manifest = get("/manifest.webmanifest?p=\(lasting)")
        XCTAssertEqual(manifest.0, 200)
        XCTAssertTrue(String(data: manifest.1, encoding: .utf8)?.contains("fullscreen") == true)
        XCTAssertEqual(get("/manifest.webmanifest?k=\(key)").0, 404, "only a paired page gets a manifest")
        let icon = get("/icon.png")
        XCTAssertEqual(icon.0, 200)
        XCTAssertEqual(Array(icon.1.prefix(4)), [0x89, 0x50, 0x4E, 0x47], "a PNG icon")

        // Forget: the lasting key stops working at once.
        service.forget(try XCTUnwrap(service.pairings.first))
        XCTAssertTrue(service.pairings.isEmpty)
        XCTAssertEqual(get("/?p=\(lasting)").0, 410)
        XCTAssertTrue(service.devices.isEmpty, "Forget drops the paired phone")
        stream.invalidateAndCancel()

        // Disconnect: a device can't come back with this key.
        let stream2 = URLSession(configuration: .ephemeral, delegate: StreamCollector { _ in }, delegateQueue: nil)
        stream2.dataTask(with: URL(string: "\(base)/events?k=\(key)&d=second-device")!).resume()
        let joined = expectation(description: "joined")
        func pollJoined() {
            if service.devices.contains(where: { $0.deviceKey == "second-device" }) { joined.fulfill() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: pollJoined) }
        }
        pollJoined()
        wait(for: [joined], timeout: 10)
        service.disconnect(try XCTUnwrap(service.devices.first(where: { $0.deviceKey == "second-device" })))
        XCTAssertEqual(get("/events?k=\(key)&d=second-device").0, 410)
        stream2.invalidateAndCancel()

        service.stop()
        XCTAssertEqual(service.phase, .stopped)
        XCTAssertNil(service.address)
    }
}

private final class StreamCollector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private var text = ""
    var onText: (String) -> Void
    init(onText: @escaping (String) -> Void) { self.onText = onText }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        text += String(data: data, encoding: .utf8) ?? ""
        onText(text)
    }
}
