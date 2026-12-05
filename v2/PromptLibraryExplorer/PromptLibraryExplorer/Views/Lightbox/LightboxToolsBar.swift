import AVFoundation
import SwiftUI

// MARK: - Tools toolbar

/// The lightbox details' tools: one row of square tiles under the file's name.
/// Images: Crop, Adjust, Export, Open With. Videos: Trim, Save Frame, Export,
/// Open With. Each runs the same action as the details panel's Tools card.
struct LightboxToolsBar: View {
    @Environment(ExplorerViewModel.self) private var vm
    let item: FileEntry
    /// The lightbox's player (video frame and trim start follow the frame on screen).
    var player: AVPlayer?
    var videoURL: URL?
    /// Video Export: saves a copy of the clip (the export presets are for images).
    var onExportVideo: (() -> Void)?

    private var media: MediaController { .shared }

    private struct Tool: Identifiable {
        let id: String
        let title: String
        let systemImage: String
        let help: String
        var isEnabled = true
        let action: () -> Void
    }

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            ForEach(tools) { tool in
                Button(action: tool.action) {
                    VStack(spacing: 6) {
                        Image(systemName: tool.systemImage)
                            .font(.appIcon(17, weight: .regular))
                            .frame(height: 20)
                        Text(tool.title)
                            .font(.appIcon(11, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(LightboxToolTileStyle())
                .disabled(!tool.isEnabled)
                .help(tool.help)
                .accessibilityLabel(tool.title)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(videoURL != nil ? "Video Tools" : "Image Tools")
    }

    private var currentSeconds: Double {
        let seconds = player?.currentTime().seconds ?? 0
        return seconds.isFinite ? max(seconds, 0) : 0
    }

    private var tools: [Tool] {
        var tools: [Tool] = []
        if let videoURL {
            tools.append(Tool(id: "trim", title: "Trim", systemImage: "scissors",
                              help: "Trim and export a clip as MP4 or an animated GIF",
                              isEnabled: !media.isExporting) {
                let start = currentSeconds
                player?.pause()
                media.openTrim(for: videoURL, startTime: start)
            })
            tools.append(Tool(id: "frame", title: "Save Frame", systemImage: "photo.badge.arrow.down",
                              help: "Save the frame on screen at full resolution (PNG or JPEG)",
                              isEnabled: !media.isSavingFrame) {
                player?.pause()
                media.saveFrame(of: videoURL, at: currentSeconds, displayName: item.name)
            })
            tools.append(Tool(id: "export", title: "Export", systemImage: "square.and.arrow.up",
                              help: "Save a copy of the video", isEnabled: onExportVideo != nil) {
                onExportVideo?()
            })
        } else {
            let editable = EditEligibility.isEditable(item.name)
            tools.append(Tool(id: "crop", title: "Crop", systemImage: "crop.rotate",
                              help: "Crop, straighten, rotate and flip (the file is never changed)",
                              isEnabled: editable && !vm.isEditorPageActive) { openEditor(.crop) })
            tools.append(Tool(id: "adjust", title: "Adjust", systemImage: "slider.horizontal.3",
                              help: "Exposure, contrast, saturation and temperature (the file is never changed)",
                              isEnabled: editable && !vm.isEditorPageActive) { openEditor(.adjust) })
            tools.append(Tool(id: "export", title: "Export", systemImage: "square.and.arrow.up",
                              help: "Resize and convert with an export preset",
                              isEnabled: vm.canExport) { vm.openExportSheet() })
        }
        tools.append(Tool(id: "openWith", title: "Open With", systemImage: "arrow.up.forward.app",
                          help: "Choose an app to open this file") { OpenWithMenu.show(for: item.url) })
        return tools
    }

    private func openEditor(_ tool: EditorTool) {
        vm.openEditor(for: item)
        if let session = vm.editorSession, session.path == item.path {
            session.tool = tool
        }
    }
}

/// A 64pt tile on the raised surface; hover lifts, press tints.
private struct LightboxToolTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LightboxToolTile(label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct LightboxToolTile<Label: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false
    let label: Label
    let isPressed: Bool

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous) }

    var body: some View {
        ZStack {
            shape.fill(Color.appElevatedSurface)
            shape.fill(isPressed ? Color.appSelected : isHovering ? Color.appHover : Color.clear)
            shape.strokeBorder(isHovering ? Color.appControlBorder : Color.appBorder, lineWidth: 1)
            label
                .foregroundStyle(
                    !isEnabled ? Color.appMuted.opacity(0.4)
                        : isHovering || isPressed ? Color.appPrimaryText : Color.appPrimaryText.opacity(0.85)
                )
        }
        .frame(height: 64)
        .contentShape(shape)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { isHovering = hovering && isEnabled }
        }
    }
}

// MARK: - Speed HUD

/// "2×" over the middle of the video when the speed changes (J / L shuttle),
/// held a moment, then faded. A plain play or pause shows nothing.
struct VideoSpeedHUD: View {
    let player: AVPlayer

    @State private var label: String?
    @State private var isVisible = false
    @State private var lastRate: Float = 0
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            if let label {
                Text(label)
                    .font(.appIcon(30, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .opacity(isVisible ? 1 : 0)
                    .accessibilityLabel("Speed \(label)")
            }
        }
        .allowsHitTesting(false)
        .onReceive(player.publisher(for: \.rate)) { rate in
            let previous = lastRate
            lastRate = rate
            // Pausing, or a plain play from a stop at normal speed, isn't a speed change.
            guard rate != 0, rate != previous, !(previous == 0 && rate == 1) else { return }
            show(VideoSpeedHUD.speedLabel(rate))
        }
    }

    private func show(_ text: String) {
        hideTask?.cancel()
        label = text
        isVisible = true
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.6)) { isVisible = false }
        }
    }

    /// "2×", "0.5×" style labels; reverse reads "−2×".
    static func speedLabel(_ rate: Float) -> String {
        let magnitude = abs(rate)
        let text = magnitude == magnitude.rounded() ? String(Int(magnitude)) : String(format: "%g", magnitude)
        return (rate < 0 ? "−" : "") + text + "×"
    }
}
