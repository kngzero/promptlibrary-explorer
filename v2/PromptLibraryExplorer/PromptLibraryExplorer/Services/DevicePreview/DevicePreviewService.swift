import AppKit
import Darwin
import Foundation
import Network
import Observation

/// Preview on Device (View ▸ Preview on Device, ⇧⌘P): a phone or tablet on the
/// same Wi-Fi scans a QR code and becomes a second screen. What Explorer shows
/// (the selection, the lightbox, a file page) appears there, and video and
/// audio play on the device instead of the Mac.
///
/// Safety: local network only (see PreviewHTTPServer); every request carries
/// the session's random key from the QR link; the phone can fetch only what
/// Explorer is showing now, never a path; Stop drops every device and retires
/// the key; a disconnected device can't come back with it.
@MainActor
@Observable
final class DevicePreviewService {
    static let shared = DevicePreviewService()

    enum Phase: Equatable {
        case stopped
        case starting
        case running
        case failed(String)
    }

    struct Device: Identifiable, Equatable {
        let id: UUID
        let deviceKey: String
        let name: String
        let address: String
        var playback: Playback?
        /// Set when this device is paired (its Home Screen icon opens the preview).
        var pairingID: UUID?
    }

    /// A phone asking to stay paired, waiting for Keep Paired / Don't Allow.
    struct PairRequest: Equatable {
        var streamID: UUID
        let deviceKey: String
        let name: String
    }

    /// What the phone reports about the video or audio playing on it.
    struct Playback: Equatable {
        var itemID: String
        var isPlaying: Bool
        var time: Double
        var duration: Double
    }

    private(set) var phase: Phase = .stopped
    private(set) var address: URL?
    private(set) var devices: [Device] = []
    private(set) var current: DevicePreviewItem.Kind?
    var isSheetShown = false
    private(set) var pairings: [DevicePreviewPairing] = []
    private(set) var pendingPairing: PairRequest?

    /// Where pairings are kept (tests use their own suite).
    @ObservationIgnored var defaults: UserDefaults = .standard {
        didSet { pairings = DevicePreviewPairings.load(from: defaults) }
    }

    var isRunning: Bool { phase == .running || phase == .starting }

    /// A device is watching: video and audio play there, not on the Mac.
    var isRoutingPlayback: Bool { phase == .running && !devices.isEmpty }

    /// What the pill says.
    var deviceSummary: String {
        switch devices.count {
        case 0: return "Waiting for a device"
        case 1: return devices[0].name
        default: return "\(devices.count) devices"
        }
    }

    /// The newest playback report, for the "Playing on …" card.
    var playback: Playback? {
        devices.compactMap(\.playback).first(where: { $0.itemID == currentItemID })
    }

    /// Set by the main window: what Explorer shows now, and how to step.
    @ObservationIgnored var targetProvider: (() -> DevicePreviewTarget?)?
    @ObservationIgnored var navigator: ((Int) -> Void)?

    @ObservationIgnored private var server: PreviewHTTPServer?
    @ObservationIgnored private var token = ""
    @ObservationIgnored private var port: UInt16 = 0
    @ObservationIgnored private var items: [String: DevicePreviewItem] = [:]
    @ObservationIgnored private var itemOrder: [String] = []
    @ObservationIgnored private var currentItemID: String?
    @ObservationIgnored private var currentTarget: DevicePreviewTarget?
    @ObservationIgnored private var currentEvent: String?
    @ObservationIgnored private var prepareTask: Task<Void, Never>?
    @ObservationIgnored private var refusedDeviceKeys: Set<String> = []
    @ObservationIgnored private var refusedPairings: Set<UUID> = []
    @ObservationIgnored private var iconPNG: Data?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    static let preferredPort: UInt16 = 8765

    private init() {
        pairings = DevicePreviewPairings.load(from: defaults)
    }

    // MARK: Start / stop

    func toggle() {
        if isRunning { stop() } else { start() }
    }

    /// Starts the server (or just shows the QR code when it is running).
    func start() {
        isSheetShown = true
        guard !isRunning else { return }
        guard let host = Self.localNetworkAddress() else {
            phase = .failed("This Mac isn't on a local network. Join Wi-Fi (or Ethernet) and try again.")
            return
        }
        phase = .starting
        token = Self.randomToken()
        refusedDeviceKeys = []
        refusedPairings = []
        let server = PreviewHTTPServer()
        server.route = { [weak self] request in
            await self?.handle(request) ?? .text(503, "Stopped")
        }
        server.onStreamClosed = { [weak self] id in
            Task { @MainActor in self?.deviceLeft(id) }
        }
        server.onFailure = { [weak self] message in
            Task { @MainActor in self?.stop(reason: "The preview stopped: \(message)") }
        }
        self.server = server
        server.start(preferredPort: Self.preferredPort) { [weak self] port in
            MainActor.assumeIsolated {
                guard let self, self.server === server else { return }
                guard let port else {
                    self.server = nil
                    self.phase = .failed("Couldn't start the preview server on this Mac.")
                    return
                }
                self.port = port
                self.address = Self.pageURL(host: host, port: port, token: self.token)
                self.phase = .running
                self.watchSystem()
                self.focusCurrent()
            }
        }
    }

    /// Ends the session: every device gets "Preview ended" and the key is retired.
    func stop(reason: String? = nil) {
        guard phase != .stopped else { return }
        server?.broadcast(event: "end", data: "{}")
        let server = self.server
        // Let the last event go out before the connections drop.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { server?.stop() }
        self.server = nil
        prepareTask?.cancel()
        pathMonitor?.cancel()
        pathMonitor = nil
        observers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        token = ""
        devices = []
        items = [:]
        itemOrder = []
        currentItemID = nil
        currentEvent = nil
        currentTarget = nil
        current = nil
        address = nil
        pendingPairing = nil
        phase = .stopped
        isSheetShown = false
        if let reason { Self.toast(reason, type: .info) }
    }

    /// Drops one device; it can't reconnect with this session's key.
    func disconnect(_ device: Device) {
        refusedDeviceKeys.insert(device.deviceKey)
        // A paired phone stays out until the next session (it keeps its pairing).
        if let pairingID = device.pairingID { refusedPairings.insert(pairingID) }
        if pendingPairing?.deviceKey == device.deviceKey { pendingPairing = nil }
        server?.close(stream: device.id, finalEvent: "end")
        devices.removeAll { $0.id == device.id }
    }

    // MARK: What the phone shows

    /// Called whenever Explorer's focus changes (selection, lightbox, file page).
    func focus(on target: DevicePreviewTarget?) {
        guard phase == .running else { return }
        guard target != currentTarget else { return }
        currentTarget = target
        prepareTask?.cancel()
        guard let target else {
            publish(nil, index: nil, count: nil)
            return
        }
        prepareTask = Task { [weak self] in
            let item = await Task.detached(priority: .userInitiated) { DevicePreviewMedia.prepare(target) }.value
            guard !Task.isCancelled, let self, self.currentTarget == target else { return }
            self.publish(item, index: target.index, count: target.count)
        }
    }

    private func focusCurrent() {
        currentTarget = nil
        focus(on: targetProvider?())
    }

    private func publish(_ item: DevicePreviewItem?, index: Int?, count: Int?) {
        guard let item else {
            currentItemID = nil
            current = nil
            currentEvent = #"{"kind":"none","name":"","facts":"Select a picture, video or audio file in Explorer"}"#
            server?.broadcast(event: "item", data: currentEvent!)
            return
        }
        items[item.id] = item
        itemOrder.removeAll { $0 == item.id }
        itemOrder.append(item.id)
        // Keep the current item and the one before (a phone may still be loading it).
        while itemOrder.count > 2 { items.removeValue(forKey: itemOrder.removeFirst()) }
        currentItemID = item.id
        current = item.kind
        currentEvent = item.eventJSON(index: index, count: count)
        server?.broadcast(event: "item", data: currentEvent!)
    }

    // MARK: Playback on the device

    /// Play / pause on every device (the "Playing on …" card, Space).
    func togglePlayback() {
        let playing = playback?.isPlaying ?? false
        sendControl(["action": playing ? "pause" : "play"])
    }

    func seek(to seconds: Double) {
        sendControl(["action": "seek", "time": max(0, seconds)])
    }

    private func sendControl(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object), let json = String(data: data, encoding: .utf8) else { return }
        server?.broadcast(event: "control", data: json)
    }

    // MARK: Pairing (Keep on Home Screen)

    /// Keep Paired: the phone gets a lasting key (only its hash stays here)
    /// and moves its page to it, so Add to Home Screen keeps that address.
    func approvePairing() {
        guard let request = pendingPairing else { return }
        pendingPairing = nil
        guard pairings.count < DevicePreviewPairings.limit,
              let index = devices.firstIndex(where: { $0.id == request.streamID })
        else { return }
        let key = Self.randomToken() + Self.randomToken()
        let pairing = DevicePreviewPairing(
            id: UUID(),
            name: DevicePreviewPairings.uniqueName(request.name, among: pairings),
            keyHash: DevicePreviewPairings.hash(key),
            pairedAt: Date(),
            lastUsed: Date()
        )
        pairings.append(pairing)
        DevicePreviewPairings.save(pairings, to: defaults)
        devices[index].pairingID = pairing.id
        server?.send(event: "paired", data: #"{"key":"\#(key)"}"#, to: request.streamID)
    }

    func denyPairing() {
        guard let request = pendingPairing else { return }
        pendingPairing = nil
        server?.send(event: "pair-denied", data: "{}", to: request.streamID)
    }

    /// Forget: the device's Home Screen icon stops working; it can pair again by scanning.
    func forget(_ pairing: DevicePreviewPairing) {
        pairings.removeAll { $0.id == pairing.id }
        DevicePreviewPairings.save(pairings, to: defaults)
        for device in devices where device.pairingID == pairing.id {
            server?.close(stream: device.id, finalEvent: "unpaired")
        }
        devices.removeAll { $0.pairingID == pairing.id }
    }

    func isConnected(_ pairing: DevicePreviewPairing) -> Bool {
        devices.contains { $0.pairingID == pairing.id }
    }

    // MARK: Requests

    private enum Access: Equatable {
        case session
        case paired(UUID)
    }

    private func access(for request: PreviewHTTPServer.Request) -> Access? {
        if Self.keysMatch(request.query["k"] ?? "", token) { return .session }
        if let key = request.query["p"], let pairing = DevicePreviewPairings.match(key, in: pairings) {
            return refusedPairings.contains(pairing.id) ? nil : .paired(pairing.id)
        }
        return nil
    }

    private func handle(_ request: PreviewHTTPServer.Request) -> PreviewHTTPServer.Response {
        guard phase == .running else {
            return request.path == "/" ? .text(410, DevicePreviewPage.endedText) : .text(403, "Forbidden")
        }
        guard Self.isAllowedHost(request.headers["host"]) else { return .text(403, "Forbidden") }
        // The Home Screen icon picture: the app's icon, nothing private.
        if request.method == "GET" || request.method == "HEAD", ["/icon.png", "/apple-touch-icon.png", "/apple-touch-icon-precomposed.png"].contains(request.path) {
            if iconPNG == nil { iconPNG = Self.iconPNG(side: 180) }
            guard let iconPNG else { return .text(404, "No icon") }
            return PreviewHTTPServer.Response(status: 200, headers: ["Cache-Control": "max-age=86400"], body: .data(iconPNG, contentType: "image/png"))
        }
        guard let access = access(for: request) else {
            guard request.path == "/" else { return .text(403, "Forbidden") }
            return .text(410, request.query["p"] != nil ? DevicePreviewPage.notPairedText : DevicePreviewPage.endedText)
        }
        let deviceKey = String((request.query["d"] ?? "").prefix(64))

        switch (request.method, request.path) {
        case ("GET", "/"), ("HEAD", "/"):
            return PreviewHTTPServer.Response(
                status: 200,
                headers: ["Content-Security-Policy": "default-src 'self'; img-src 'self'; media-src 'self'; manifest-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'"],
                body: .data(Data(DevicePreviewPage.html.utf8), contentType: "text/html; charset=utf-8")
            )

        case ("GET", "/events"):
            guard !deviceKey.isEmpty, !refusedDeviceKeys.contains(deviceKey) else { return .text(410, "Disconnected") }
            // One stream per device: a reconnect replaces the old one.
            if let old = devices.first(where: { $0.deviceKey == deviceKey }) {
                server?.close(stream: old.id)
                devices.removeAll { $0.id == old.id }
            }
            let id = UUID()
            var name = Self.deviceName(userAgent: request.headers["user-agent"])
            var pairingID: UUID?
            if case .paired(let pid) = access, let index = pairings.firstIndex(where: { $0.id == pid }) {
                pairingID = pid
                name = pairings[index].name
                pairings[index].lastUsed = Date()
                DevicePreviewPairings.save(pairings, to: defaults)
            }
            if pendingPairing?.deviceKey == deviceKey { pendingPairing?.streamID = id }
            devices.append(Device(id: id, deviceKey: deviceKey, name: name, address: request.remoteAddress, pairingID: pairingID))
            if devices.count == 1 { isSheetShown = false }
            if let event = currentEvent {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.server?.send(event: "item", data: event, to: id)
                }
            }
            return PreviewHTTPServer.Response(status: 200, body: .eventStream(id))

        case (let method, let path) where (method == "GET" || method == "HEAD") && path.hasPrefix("/media/"):
            let id = String(path.dropFirst("/media/".count))
            guard let item = items[id] else { return .text(404, "Not showing") }
            if let data = item.data {
                return PreviewHTTPServer.Response(status: 200, body: .data(data, contentType: item.mimeType ?? "application/octet-stream"))
            }
            if let file = item.fileURL {
                return PreviewHTTPServer.Response(status: 200, body: .file(file, contentType: item.mimeType ?? "application/octet-stream"))
            }
            return .text(404, "Nothing to send")

        case ("POST", "/report"):
            guard let index = devices.firstIndex(where: { $0.deviceKey == deviceKey }),
                  let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
                  let itemID = object["id"] as? String
            else { return PreviewHTTPServer.Response(status: 204) }
            devices[index].playback = Playback(
                itemID: itemID,
                isPlaying: object["playing"] as? Bool ?? false,
                time: (object["time"] as? NSNumber)?.doubleValue ?? 0,
                duration: (object["duration"] as? NSNumber)?.doubleValue ?? 0
            )
            return PreviewHTTPServer.Response(status: 204)

        case ("POST", "/pair"):
            guard access == .session, let device = devices.first(where: { $0.deviceKey == deviceKey }) else {
                return .text(409, "This phone is already paired, or it isn't connected.")
            }
            guard pairings.count < DevicePreviewPairings.limit else {
                return .text(409, "Your Mac already has \(DevicePreviewPairings.limit) paired devices. Forget one in Explorer, then try again.")
            }
            if let pending = pendingPairing, pending.deviceKey != deviceKey {
                return .text(409, "Another device is asking right now. Try again in a moment.")
            }
            pendingPairing = PairRequest(streamID: device.id, deviceKey: deviceKey, name: device.name)
            NSApp?.requestUserAttention(.informationalRequest)
            return PreviewHTTPServer.Response(status: 202)

        case ("POST", "/pair/cancel"):
            if pendingPairing?.deviceKey == deviceKey { pendingPairing = nil }
            return PreviewHTTPServer.Response(status: 204)

        case ("GET", "/manifest.webmanifest"):
            guard case .paired = access, let key = request.query["p"] else { return .text(404, "Not found") }
            return PreviewHTTPServer.Response(status: 200, body: .data(Self.manifest(pairKey: key), contentType: "application/manifest+json"))

        case ("POST", "/nav"):
            guard devices.contains(where: { $0.deviceKey == deviceKey }),
                  let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
                  let direction = object["dir"] as? String
            else { return PreviewHTTPServer.Response(status: 204) }
            navigator?(direction == "prev" ? -1 : 1)
            return PreviewHTTPServer.Response(status: 204)

        default:
            return .text(404, "Not found")
        }
    }

    private func deviceLeft(_ id: UUID) {
        devices.removeAll { $0.id == id }
        if pendingPairing?.streamID == id { pendingPairing = nil }
    }

    // MARK: System

    /// Sleep or quitting ends the session; a new network address gets a new code.
    private func watchSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        })
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.networkChanged() }
        }
        monitor.start(queue: .main)
        pathMonitor = monitor
    }

    private func networkChanged() {
        guard phase == .running else { return }
        guard let host = Self.localNetworkAddress() else {
            stop(reason: "The preview stopped: this Mac left the local network.")
            return
        }
        let url = Self.pageURL(host: host, port: port, token: token)
        if url != address {
            address = url
            Self.toast("This Mac's network address changed. Scan the new code to keep previewing.", type: .info)
            isSheetShown = true
        }
    }

    private static func toast(_ message: String, type: ToastType) {
        PromptLibraryAutomation.viewModel?.showToast(message, type: type)
    }

    // MARK: Helpers (pure, tested)

    static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Constant-time comparison.
    nonisolated static func keysMatch(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard !y.isEmpty, x.count == y.count else { return false }
        var difference: UInt8 = 0
        for i in 0..<x.count { difference |= x[i] ^ y[i] }
        return difference == 0
    }

    /// The Host header must be an address (or localhost), never a name: a web
    /// page elsewhere can't point its own name at this server.
    static func isAllowedHost(_ host: String?) -> Bool {
        guard var host = host?.trimmingCharacters(in: .whitespaces), !host.isEmpty else { return false }
        if host.hasPrefix("["), let close = host.firstIndex(of: "]") {
            host = String(host[host.index(after: host.startIndex)..<close])
        } else if let colon = host.lastIndex(of: ":"), host.filter({ $0 == ":" }).count == 1 {
            host = String(host[..<colon])
        }
        if host == "localhost" { return true }
        return IPv4Address(host) != nil || IPv6Address(host) != nil
    }

    /// The web-app manifest a paired page links to (Android's Add to Home
    /// screen; iPhone uses the page's own address and meta tags).
    static func manifest(pairKey: String) -> Data {
        var start = URLComponents()
        start.path = "/"
        start.queryItems = [URLQueryItem(name: "p", value: pairKey)]
        let object: [String: Any] = [
            "name": "Explorer Preview",
            "short_name": "Preview",
            "start_url": start.string ?? "/",
            "scope": "/",
            "display": "fullscreen",
            "background_color": "#000000",
            "theme_color": "#000000",
            "icons": [["src": "/icon.png", "sizes": "180x180", "type": "image/png"]],
        ]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    /// The app icon on black, cropped past macOS's margin so it fills an iOS tile.
    static func iconPNG(side: Int) -> Data? {
        let icon = NSApplication.shared.applicationIconImage ?? NSImage(named: NSImage.applicationIconName)
        guard let icon,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let size = CGFloat(side)
        NSColor.black.setFill()
        NSRect(x: 0, y: 0, width: size, height: size).fill()
        let bleed = size * 0.12
        icon.draw(in: NSRect(x: -bleed, y: -bleed, width: size + bleed * 2, height: size + bleed * 2), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    static func pageURL(host: String, port: UInt16, token: String) -> URL? {
        let literal = host.contains(":") ? "[\(host)]" : host
        return URL(string: "http://\(literal):\(port)/?k=\(token)")
    }

    static func deviceName(userAgent: String?) -> String {
        let agent = userAgent ?? ""
        if agent.contains("iPhone") { return "iPhone" }
        if agent.contains("iPad") { return "iPad" }
        if agent.contains("Android") { return agent.contains("Mobile") ? "Android phone" : "Android tablet" }
        if agent.contains("Macintosh") && agent.contains("Safari") && !agent.contains("Chrome") { return "iPad" }
        return "Browser"
    }

    /// The Mac's address on the local network: Wi-Fi first, then other
    /// interfaces, IPv4 in the private ranges.
    static func localNetworkAddress() -> String? {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
        defer { freeifaddrs(pointer) }
        var candidates: [(name: String, address: String)] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0,
                  let addr = entry.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET)
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let address = String(cString: host)
            guard PreviewHTTPServer.isLocalNetworkAddress(address), !address.hasPrefix("127."), !address.hasPrefix("169.254.") else { continue }
            candidates.append((String(cString: entry.pointee.ifa_name), address))
        }
        return (candidates.first(where: { $0.name == "en0" }) ?? candidates.first(where: { $0.name.hasPrefix("en") }) ?? candidates.first)?.address
    }
}
