import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

// MARK: - Title bar

/// The title bar's Preview on Device control: a phone button while stopped;
/// while running, a pill with a live dot ("Previewing on iPhone") that opens
/// the connected devices, Show QR Code… and Stop Preview.
struct DevicePreviewToolbarControl: View {
    @State private var menuShown = false
    private var service: DevicePreviewService { .shared }

    var body: some View {
        if service.isRunning {
            Button { menuShown.toggle() } label: {
                HStack(spacing: 8) {
                    LiveDot(color: service.devices.isEmpty ? .yellow : .green)
                    Text(service.devices.isEmpty ? "Preview on Device" : "Previewing on \(service.deviceSummary)")
                        .font(.appSans(12, .semibold))
                        .foregroundStyle(Color.appPrimaryText)
                    Image(systemName: "chevron.down")
                        .font(.appIcon(8, weight: .heavy))
                        .foregroundStyle(Color.appMuted)
                }
                .padding(.leading, 12)
                .padding(.trailing, 10)
                .frame(height: 30)
                .background(Capsule().fill(Color.appSurface))
                .overlay(Capsule().strokeBorder(Color.appLine, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Preview on Device is running")
            .accessibilityLabel(service.devices.isEmpty ? "Preview on Device, waiting for a device" : "Previewing on \(service.deviceSummary)")
            .popover(isPresented: $menuShown, arrowEdge: .bottom) {
                DevicePreviewMenu { menuShown = false }
            }
        } else {
            Button { service.start() } label: {
                Image(systemName: "iphone")
                    .font(.appIcon(15, weight: .regular))
            }
            .help("Preview on Device (⇧⌘P)")
            .accessibilityLabel("Preview on Device")
        }
    }
}

/// The pill's menu (canvas: "Previewing on a phone").
private struct DevicePreviewMenu: View {
    let dismiss: () -> Void
    private var service: DevicePreviewService { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(service.devices.isEmpty ? "WAITING" : "CONNECTED")
                .font(.appSans(10, .bold))
                .tracking(2)
                .foregroundStyle(Color.appMuted)
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 4)
            if service.devices.isEmpty {
                Text("No device yet. Scan the QR code with a phone on this Wi-Fi.")
                    .font(.appCaption)
                    .foregroundStyle(Color.appSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
            }
            ForEach(service.devices) { device in
                HStack(spacing: 10) {
                    Image(systemName: device.name.contains("iPad") || device.name.contains("tablet") ? "ipad" : "iphone")
                        .font(.appIcon(14))
                        .foregroundStyle(Color.appSecondaryText)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.name)
                            .font(.appSans(13, .semibold))
                            .foregroundStyle(Color.appPrimaryText)
                        Text(deviceStatus(device))
                            .font(.appCaption)
                            .foregroundStyle(Color.appMuted)
                    }
                    Spacer(minLength: 8)
                    Button("Disconnect") { service.disconnect(device) }
                        .buttonStyle(InspectorChipButtonStyle(height: 28, horizontalPadding: 12))
                        .help("Ends the preview on this device; it can't reconnect with this code")
                }
                .padding(.vertical, 6)
                .padding(.leading, 10)
                .padding(.trailing, 6)
            }
            Rectangle().fill(Color.appLine).frame(height: 1).padding(.vertical, 6).padding(.horizontal, 4)
            if !service.pairings.isEmpty {
                // Paired: phones kept on a Home Screen (canvas: the pill's menu).
                Text("PAIRED")
                    .font(.appSans(10, .bold))
                    .tracking(2)
                    .foregroundStyle(Color.appMuted)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
                    .padding(.bottom, 4)
                ForEach(service.pairings) { pairing in
                    HStack(spacing: 10) {
                        Image(systemName: pairing.name.contains("iPad") || pairing.name.contains("tablet") ? "ipad" : "iphone")
                            .font(.appIcon(14))
                            .foregroundStyle(Color.appSecondaryText)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pairing.name)
                                .font(.appSans(13, .semibold))
                                .foregroundStyle(Color.appPrimaryText)
                            Text(DevicePreviewPairings.status(pairing, connected: service.isConnected(pairing)))
                                .font(.appCaption)
                                .foregroundStyle(Color.appMuted)
                        }
                        Spacer(minLength: 8)
                        Button("Forget") { service.forget(pairing) }
                            .buttonStyle(InspectorChipButtonStyle(height: 28, horizontalPadding: 12))
                            .help("This device's Home Screen icon stops working; it can pair again by scanning")
                    }
                    .padding(.vertical, 6)
                    .padding(.leading, 10)
                    .padding(.trailing, 6)
                }
                Rectangle().fill(Color.appLine).frame(height: 1).padding(.vertical, 6).padding(.horizontal, 4)
            }
            menuRow("Show QR Code…", systemImage: "qrcode") {
                dismiss()
                service.isSheetShown = true
            }
            menuRow("Stop Preview", systemImage: "stop.fill", shortcut: "⇧⌘P") {
                dismiss()
                service.stop()
            }
            Text(service.pairings.isEmpty
                 ? "Local network only. Stopping disconnects every device and retires the QR code."
                 : "Local network only. Stopping disconnects every device and retires the QR code. Paired devices reconnect from their Home Screen the next time you start.")
                .font(.appCaption)
                .foregroundStyle(Color.appMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
        }
        .padding(8)
        .frame(width: 300)
    }

    private func deviceStatus(_ device: DevicePreviewService.Device) -> String {
        var parts = [device.address]
        if let playback = device.playback { parts.append(playback.isPlaying ? "playing" : "paused") }
        if device.pairingID != nil { parts.append("paired") }
        return parts.joined(separator: " · ")
    }

    private func menuRow(_ title: String, systemImage: String, shortcut: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.appIcon(13))
                    .frame(width: 16)
                Text(title)
                    .font(.appSans(13, .semibold))
                Spacer()
                if let shortcut {
                    Text(shortcut)
                        .font(.appSans(13))
                        .foregroundStyle(Color.appMuted)
                }
            }
            .foregroundStyle(Color.appPrimaryText)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowButtonStyle())
    }
}

private struct MenuRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hovering(configuration: configuration)
    }

    private struct Hovering: View {
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.appPrimaryText.opacity(configuration.isPressed ? 0.14 : hovering ? 0.08 : 0))
                )
                .onHover { hovering = $0 }
        }
    }
}

/// The running dot, with a soft halo.
struct LiveDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .background(Circle().fill(color.opacity(0.2)).frame(width: 16, height: 16))
            .accessibilityHidden(true)
    }
}

// MARK: - QR sheet

/// Preview on Device's sheet (canvas: "Preview on Device · the QR code").
struct DevicePreviewSheet: View {
    @State private var copied = false
    private var service: DevicePreviewService { .shared }

    var body: some View {
        VStack(spacing: 18) {
            Text("PREVIEW ON DEVICE")
                .font(.appDisplay(22))
                .foregroundStyle(Color.appPrimaryText)
            switch service.phase {
            case .failed(let message):
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Color.appMuted)
                Text(message)
                    .font(.appBody)
                    .foregroundStyle(Color.appSecondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Close") { service.isSheetShown = false }
                        .buttonStyle(InspectorChipButtonStyle(height: 44, fullWidth: true))
                    Button("Try Again") { service.start() }
                        .buttonStyle(InspectorChipButtonStyle(filled: true, height: 44, fullWidth: true))
                }
            default:
                Text("Scan with your phone's camera. Pictures, video and audio you select here then play on the phone.")
                    .font(.appBody)
                    .foregroundStyle(Color.appSecondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                qrCode
                if let address = service.address {
                    HStack(spacing: 6) {
                        Text(Self.displayAddress(address))
                            .font(.appSans(12, .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.appSecondaryText)
                            .textSelection(.enabled)
                        Button {
                            ClipboardService.copyString(address.absoluteString)
                            copied = true
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.appIcon(11, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.appSecondaryText)
                        .help("Copy the full link (it includes this session's key)")
                        .accessibilityLabel("Copy the link")
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 10)
                    .frame(height: 34)
                    .background(Capsule().fill(Color.appGround))
                    .overlay(Capsule().strokeBorder(Color.appLine, lineWidth: 1))
                }
                HStack(spacing: 8) {
                    LiveDot(color: service.devices.isEmpty ? .yellow : .green)
                    Text(statusText)
                        .font(.appSans(13, .semibold))
                        .foregroundStyle(Color.appPrimaryText)
                }
                .accessibilityElement(children: .combine)
                Text("Same Wi-Fi only. The code works until you stop the preview.")
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
                HStack(spacing: 10) {
                    Button("Stop") { service.stop() }
                        .buttonStyle(InspectorChipButtonStyle(height: 44, fullWidth: true))
                        .help("Stop the preview and retire this code")
                    Button("Done") { service.isSheetShown = false }
                        .buttonStyle(InspectorChipButtonStyle(filled: true, height: 44, fullWidth: true))
                        .keyboardShortcut(.defaultAction)
                        .help("Keep it running; the pill in the title bar brings this back")
                }
            }
        }
        .padding(28)
        .frame(width: 440)
        .background(Color.appBackground)
    }

    private var statusText: String {
        switch service.phase {
        case .starting: return "Starting…"
        case .running: return service.devices.isEmpty ? "Waiting for a device…" : "\(service.deviceSummary) connected"
        default: return ""
        }
    }

    @ViewBuilder
    private var qrCode: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white)
            if let address = service.address, let image = QRCodeImage.make(address.absoluteString) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .aspectRatio(1, contentMode: .fit)
                    .padding(16)
                    .accessibilityLabel("QR code that opens the preview page")
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: 232, height: 232)
    }

    /// "http://192.168.1.20:8765" (the key stays out of the label).
    static func displayAddress(_ url: URL) -> String {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.query = nil
        components?.path = ""
        return components?.string ?? url.absoluteString
    }
}

// MARK: - Keep Paired

/// A phone asks to stay paired (canvas: "A phone asks to stay paired").
struct DevicePreviewPairSheet: View {
    let request: DevicePreviewService.PairRequest
    private var service: DevicePreviewService { .shared }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: request.name.contains("iPad") || request.name.contains("tablet") ? "ipad.badge.plus" : "iphone.badge.plus")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Color.appSecondaryText)
                .accessibilityHidden(true)
            Text("KEEP \(request.name.uppercased()) PAIRED?")
                .font(.appDisplay(22))
                .foregroundStyle(Color.appPrimaryText)
                .multilineTextAlignment(.center)
            Text("It wants an icon on its Home Screen. Once paired, the icon opens the preview full screen whenever Preview on Device is on, without scanning a code.")
                .font(.appBody)
                .foregroundStyle(Color.appSecondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("Only on this Wi-Fi. Forget it any time from the preview menu in the title bar.")
                .font(.appCaption)
                .foregroundStyle(Color.appMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Don't Allow") { service.denyPairing() }
                    .buttonStyle(InspectorChipButtonStyle(height: 44, fullWidth: true))
                    .keyboardShortcut(.cancelAction)
                Button("Keep Paired") { service.approvePairing() }
                    .buttonStyle(InspectorChipButtonStyle(filled: true, height: 44, fullWidth: true))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(28)
        .frame(width: 400)
        .background(Color.appBackground)
    }
}

enum QRCodeImage {
    static func make(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}

// MARK: - Playing on the device

/// Shown where Explorer would play video or audio while a device is watching:
/// the media plays on the device, and these controls drive it.
struct DevicePlaybackCard: View {
    var compact = false
    @State private var scrubTime: Double?
    private var service: DevicePreviewService { .shared }

    var body: some View {
        let playback = service.playback
        VStack(spacing: compact ? 12 : 18) {
            Image(systemName: service.devices.first?.name.contains("iPad") == true ? "ipad" : "iphone")
                .font(.system(size: compact ? 44 : 64, weight: .ultraLight))
                .foregroundStyle(Color.appSecondaryText)
            Text("Playing on \(service.deviceSummary)")
                .font(.appSans(compact ? 13 : 15, .bold))
                .foregroundStyle(Color.appPrimaryText)
            HStack(spacing: 8) {
                Button { service.togglePlayback() } label: {
                    Image(systemName: playback?.isPlaying == true ? "pause.fill" : "play.fill")
                        .font(.appIcon(compact ? 11 : 13, weight: .bold))
                        .foregroundStyle(Color.appChosenInk)
                        .frame(width: compact ? 30 : 36, height: compact ? 30 : 36)
                        .background(Circle().fill(Color.appPrimaryText))
                }
                .buttonStyle(.plain)
                .help("Play / Pause on the device (Space)")
                .accessibilityLabel(playback?.isPlaying == true ? "Pause on the device" : "Play on the device")
                Text(Self.clock(scrubTime ?? playback?.time ?? 0))
                    .font(.appSans(10, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.appSecondaryText)
                Slider(
                    value: Binding(
                        get: { scrubTime ?? playback?.time ?? 0 },
                        set: { scrubTime = $0 }
                    ),
                    in: 0...max(playback?.duration ?? 0, 0.1)
                ) { editing in
                    if !editing, let time = scrubTime {
                        service.seek(to: time)
                        scrubTime = nil
                    }
                }
                .controlSize(.mini)
                .disabled((playback?.duration ?? 0) <= 0)
                .accessibilityLabel("Position on the device")
                Text(Self.clock(playback?.duration ?? 0))
                    .font(.appSans(10, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.appMuted)
            }
            .frame(maxWidth: compact ? .infinity : 420)
        }
        .padding(compact ? 18 : 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
