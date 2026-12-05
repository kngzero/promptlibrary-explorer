import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Trim Video / Trim Audio (Tools, the context menu, File ▸ Trim & Export Clip…, the
/// lightbox's Trim…): a full page over the content browser and the details panel, like
/// the image editor. The player fills the page; below it the in / out handles sit over a
/// frame strip (or, for audio, the waveform), with real-time scrubbing. The inspector
/// holds the range, the format and where to save, then Cancel / Export (the same
/// layout as the image editor's inspector). Video exports as MP4 (H.264 / HEVC; passthrough
/// when the codec already matches) or an animated GIF; audio as M4A. The original is
/// never modified or overwritten. Esc closes, Space plays the range, ← / → step, I / O
/// set the in and out points.
struct MediaTrimPageView: View {
    let session: MediaTrimSession

    private var media: MediaController { MediaController.shared }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().background(Color.appBorder)
            if let loadError = session.loadError {
                FeatureEmptyState(systemImage: session.isAudioOnly ? "waveform" : "film", title: "Can't Trim This File", message: loadError) {
                    EmptyView()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let info = session.info {
                HStack(spacing: 0) {
                    VStack(spacing: AppSpacing.lg) {
                        stage(info: info)
                        MediaTrimTimeline(
                            range: Bindable(session).range,
                            playhead: session.playhead,
                            frames: session.strip?.frames ?? [],
                            waveform: session.waveform,
                            onScrub: { session.scrub(to: $0) }
                        )
                        .frame(height: info.hasVideo ? 64 : 120)
                        Text("Space plays the range · ← / → step (⇧ for 10) · I / O set the in and out points · Esc closes")
                            .font(.appCaption)
                            .foregroundStyle(Color.appMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(AppSpacing.xl)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .disabled(media.isExporting)
                    Rectangle().fill(Color.appBorder).frame(width: 1)
                    inspector(info: info)
                        .frame(width: 280)
                        .background(Color.appSurface.opacity(0.6))
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.appBackground)
        .task(id: session.id) { await session.load() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(session.isAudioOnly ? "Trim Audio" : "Trim Video")
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: session.isAudioOnly ? "waveform" : "scissors")
                .font(.appIcon(15, weight: .semibold))
                .foregroundStyle(Color.appAccent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                Text(session.isAudioOnly ? "Trim Audio" : "Trim Video")
                    .font(.appTitle)
                    .foregroundStyle(Color.appPrimaryText)
                Text(session.name)
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: AppSpacing.lg)
        }
        .padding(.horizontal, AppSpacing.xl)
        .padding(.vertical, AppSpacing.md)
        .background(Color.appSurface)
    }

    // MARK: Stage

    @ViewBuilder
    private func stage(info: MediaFrameExtractor.VideoInfo) -> some View {
        if info.hasVideo {
            MediaPlayerLayerView(player: session.player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black, in: RoundedRectangle(cornerRadius: AppRadius.md))
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.md))
                .overlay { TrimPlayOverlay(isPlaying: session.isPlaying) { session.togglePlay() } }
        } else {
            VStack(spacing: AppSpacing.sm) {
                Image(systemName: "waveform")
                    .font(.appIcon(40, weight: .light))
                    .foregroundStyle(Color.appAccent)
                Text(MediaTimeMath.displayTimecode(session.playhead))
                    .font(.appIcon(28, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.appPrimaryText)
                Button { session.togglePlay() } label: {
                    Image(systemName: session.isPlaying ? "pause.fill" : "play.fill")
                        .font(.appIcon(16, weight: .semibold))
                }
                .buttonStyle(InspectorRoundButtonStyle(diameter: 44))
                .help(session.isPlaying ? "Pause (Space)" : "Play the range, looping (Space)")
                .accessibilityLabel(session.isPlaying ? "Pause" : "Play the range")
                .padding(.top, AppSpacing.sm)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.appCanvasBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: AppRadius.md))
        }
    }

    // MARK: Inspector

    private func inspector(info: MediaFrameExtractor.VideoInfo) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    rangeSection
                    formatSection(info: info)
                    destinationSection
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .disabled(media.isExporting)

            if let job = media.exportJob {
                VStack(alignment: .leading, spacing: 12) {
                    Rectangle().fill(Color.appLine).frame(height: 1)
                    Text("Exporting…")
                        .font(.appFootnote)
                        .foregroundStyle(Color.appMuted)
                    ProgressView(value: job.progress)
                        .tint(Color.appPrimaryText)
                        .accessibilityLabel("Export Progress")
                    Button("Cancel Export") { media.cancelExport() }
                        .buttonStyle(InspectorChipButtonStyle(height: 36, fullWidth: true))
                }
            } else {
                InspectorFooter(
                    note: "The original file is never changed.",
                    cancelHelp: "Close without exporting (Esc)",
                    onCancel: { media.closeTrim() }
                ) {
                    Button("Export") { export() }
                        .buttonStyle(InspectorChipButtonStyle(filled: true, height: 36, fullWidth: true))
                        .disabled(!session.canExport)
                        .help("Export the range as a new file")
                }
            }
        }
        .padding(18)
    }

    private var rangeSection: some View {
        InspectorSection("Range", showsRule: false, trailing: {
            InspectorHeaderValue(text: String(format: "%.1f s", session.range.length))
        }) {
            VStack(spacing: AppSpacing.sm) {
                readout("In", MediaTimeMath.displayTimecode(session.range.start))
                readout("Out", MediaTimeMath.displayTimecode(session.range.end))
                readout("Length", MediaTimeMath.displayTimecode(session.range.length))
            }
            HStack(spacing: AppSpacing.sm) {
                Button("Set In") { session.setIn() }
                    .buttonStyle(InspectorChipButtonStyle(fullWidth: true))
                    .help("Start at the playhead (I)")
                Button("Set Out") { session.setOut() }
                    .buttonStyle(InspectorChipButtonStyle(fullWidth: true))
                    .help("End at the playhead (O)")
            }
        }
    }

    private func readout(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.appCallout)
                .foregroundStyle(Color.appMuted)
            Spacer()
            Text(value)
                .font(.appMono)
                .foregroundStyle(Color.appPrimaryText)
        }
        .accessibilityElement(children: .combine)
    }

    /// The pill's three kinds; MP4 carries the codec choice below it.
    private enum FormatKind: String, CaseIterable {
        case mp4 = "MP4", gif = "GIF", m4a = "M4A"
    }

    private var formatKind: FormatKind {
        switch session.options.format {
        case .h264, .hevc: return .mp4
        case .gif: return .gif
        case .m4a: return .m4a
        }
    }

    private func select(_ kind: FormatKind) {
        switch kind {
        case .mp4: if formatKind != .mp4 { session.options.format = .h264 }
        case .gif: session.options.format = .gif
        case .m4a: session.options.format = .m4a
        }
    }

    @ViewBuilder
    private func formatSection(info: MediaFrameExtractor.VideoInfo) -> some View {
        @Bindable var session = session
        InspectorSection("Format") {
            if info.hasVideo {
                InspectorPill(
                    options: FormatKind.allCases,
                    selected: formatKind,
                    onSelect: { select($0) },
                    title: \.rawValue,
                    isEnabled: { $0 != .m4a || info.hasAudio },
                    accessibilityLabel: "Format"
                )
            }

            switch session.options.format {
            case .m4a:
                Text(info.hasVideo
                     ? "The sound only, as \(MediaClipExportOptions.Format.m4a.title), re-encoded at high quality."
                     : "\(MediaClipExportOptions.Format.m4a.title), re-encoded at high quality.")
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
                    .fixedSize(horizontal: false, vertical: true)
            case .gif:
                InspectorSliderRow(
                    title: "Frame rate",
                    valueText: "\(session.options.gifFPS) fps",
                    value: Binding(get: { Double(session.options.gifFPS) }, set: { session.options.gifFPS = Int($0.rounded()) }),
                    range: Double(MediaClipExportOptions.gifFPSRange.lowerBound)...Double(MediaClipExportOptions.gifFPSRange.upperBound)
                )
                Picker("Maximum width", selection: $session.options.gifMaxWidth) {
                    ForEach(MediaClipExportOptions.gifWidths, id: \.self) { width in
                        Text("\(width) px").tag(width)
                    }
                }
                .font(.appCallout)
                Toggle("Loop forever", isOn: $session.options.gifLoops)
                    .font(.appCallout)
                Text(gifSummary(info: info))
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
                    .fixedSize(horizontal: false, vertical: true)
            case .h264, .hevc:
                InspectorPill(
                    options: [MediaClipExportOptions.Format.h264, .hevc],
                    selected: session.options.format,
                    onSelect: { session.options.format = $0 },
                    title: { $0 == .hevc ? "HEVC" : "H.264" },
                    accessibilityLabel: "Codec"
                )
                Text(movieSummary(info: info))
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var destinationSection: some View {
        @Bindable var session = session
        InspectorSection("Save To") {
            Picker("Save To", selection: $session.saveNextToOriginal) {
                Text("Next to the original").tag(true)
                Text("Choose when exporting…").tag(false)
            }
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Save to")
            if session.saveNextToOriginal {
                Text(media.defaultTrimDestination(for: session.url, format: session.options.format).lastPathComponent)
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private func movieSummary(info: MediaFrameExtractor.VideoInfo) -> String {
        let format = session.options.format
        let matches = (format == .h264 && info.codec == kCMVideoCodecType_H264)
            || (format == .hevc && info.codec == kCMVideoCodecType_HEVC)
        let codecNote = matches
            ? "Copied without re-encoding where possible (cuts snap near keyframes)."
            : "The clip is re-encoded to \(format == .hevc ? "HEVC" : "H.264") at the highest quality."
        return codecNote + (info.hasAudio ? " Audio is kept." : "")
    }

    private func gifSummary(info: MediaFrameExtractor.VideoInfo) -> String {
        let range = session.range
        let frames = MediaTimeMath.gifFrameTimes(start: range.start, length: range.length, fps: session.options.gifFPS).count
        let size = MediaClipExporter.gifFrameSize(natural: info.naturalSize, maxWidth: session.options.gifMaxWidth)
        return "\(frames) frames at \(Int(size.width))×\(Int(size.height)). GIFs have no sound and grow quickly with length, size and frame rate."
    }

    // MARK: Export

    private func export() {
        if session.isPlaying { session.togglePlay() }
        guard let destination = session.exportDestination() else { return }
        media.startExport(source: session.url, range: session.range, options: session.options, destination: destination) { success in
            if success { media.closeTrim() }
        }
    }
}

// MARK: - Timeline

/// Frame strip (or, for audio, a waveform) with draggable in / out handles, a dimmed
/// outside region and a playhead. Dragging a handle moves that point (and shows its
/// frame); dragging elsewhere scrubs.
struct MediaTrimTimeline: View {
    @Binding var range: MediaTrimRange
    let playhead: Double
    let frames: [NSImage]
    /// Normalized peaks (0…1), drawn when there are no frames.
    var waveform: [Float] = []
    let onScrub: (Double) -> Void

    private enum DragTarget { case start, end, scrub }
    @State private var dragTarget: DragTarget?

    private let handleWidth: CGFloat = 10

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let x0 = width * range.startFraction
            let x1 = width * range.endFraction
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if frames.isEmpty {
                        Rectangle().fill(Color.appSurface)
                            .overlay { if !waveform.isEmpty { waveformBars } }
                    } else {
                        ForEach(frames.indices, id: \.self) { index in
                            Image(nsImage: frames[index])
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: width / CGFloat(frames.count), height: height)
                                .clipped()
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.sm))

                // Outside the range recedes.
                Rectangle().fill(Color.black.opacity(0.55)).frame(width: max(x0, 0))
                Rectangle().fill(Color.black.opacity(0.55)).frame(width: max(width - x1, 0)).offset(x: x1)

                // The kept range.
                RoundedRectangle(cornerRadius: AppRadius.xs)
                    .strokeBorder(Color.white, lineWidth: 2)
                    .frame(width: max(x1 - x0, 2))
                    .offset(x: x0)

                handle(label: "In Point", value: range.start).offset(x: x0 - handleWidth / 2)
                handle(label: "Out Point", value: range.end).offset(x: x1 - handleWidth / 2)

                if range.duration > 0 {
                    Rectangle()
                        .fill(Color.appCredit)
                        .frame(width: 2, height: height + 6)
                        .shadow(color: Color.black.opacity(0.5), radius: 1)
                        .offset(x: width * min(max(playhead / range.duration, 0), 1) - 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard width > 0 else { return }
                        if dragTarget == nil {
                            let startX = value.startLocation.x
                            if abs(startX - x0) <= handleWidth { dragTarget = .start }
                            else if abs(startX - x1) <= handleWidth { dragTarget = .end }
                            else { dragTarget = .scrub }
                        }
                        let fraction = MediaTimeMath.fraction(forX: value.location.x, width: width)
                        switch dragTarget {
                        case .start:
                            range.setStart(fraction: fraction)
                            onScrub(range.start)
                        case .end:
                            range.setEnd(fraction: fraction)
                            onScrub(range.end)
                        default:
                            onScrub(MediaTimeMath.time(forFraction: fraction, duration: range.duration))
                        }
                    }
                    .onEnded { _ in dragTarget = nil }
            )
        }
        .accessibilityElement(children: .contain)
        .help("Drag the handles to set the in and out points; drag elsewhere to scrub")
    }

    private var waveformBars: some View {
        Canvas { context, size in
            let count = waveform.count
            guard count > 0 else { return }
            let step = size.width / CGFloat(count)
            let mid = size.height / 2
            var path = Path()
            for (index, peak) in waveform.enumerated() {
                let half = max(CGFloat(peak) * (size.height / 2 - 4), 0.5)
                path.addRect(CGRect(x: CGFloat(index) * step, y: mid - half, width: max(step - 0.5, 0.5), height: half * 2))
            }
            context.fill(path, with: .color(Color.appAccent.opacity(0.7)))
        }
        .accessibilityHidden(true)
    }

    private func handle(label: String, value: Double) -> some View {
        // On-image chrome: white handles in both appearances (the playhead is yellow).
        RoundedRectangle(cornerRadius: AppRadius.xs)
            .fill(Color.white)
            .frame(width: handleWidth)
            .overlay(
                Capsule().fill(Color.black.opacity(0.55)).frame(width: 2, height: 16)
            )
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(MediaTimeMath.displayTimecode(value))
            .accessibilityAdjustableAction { direction in
                let step = max(range.duration / 50, 0.1)
                let delta = direction == .increment ? step : -step
                if label == "In Point" { range.setStart(range.start + delta) } else { range.setEnd(range.end + delta) }
            }
    }
}

// MARK: - Play overlay

/// The round play button centred on the player: always shown while paused, on hover
/// while playing. A click anywhere on the picture plays / pauses too.
private struct TrimPlayOverlay: View {
    let isPlaying: Bool
    let toggle: () -> Void
    @State private var isHovering = false

    var body: some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: toggle)
            Button(action: toggle) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(Color.black.opacity(0.6)))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(!isPlaying || isHovering ? 1 : 0)
            .help(isPlaying ? "Pause (Space)" : "Play the range, looping (Space)")
            .accessibilityLabel(isPlaying ? "Pause" : "Play the range")
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) { isHovering = hovering }
        }
    }
}

// MARK: - Player layer

/// A bare AVPlayerLayer (no transport controls: the trim sheet has its own).
struct MediaPlayerLayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerLayerNSView {
        let view = PlayerLayerNSView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ nsView: PlayerLayerNSView, context: Context) {
        if nsView.playerLayer.player !== player { nsView.playerLayer.player = player }
    }

    static func dismantleNSView(_ nsView: PlayerLayerNSView, coordinator: ()) {
        nsView.playerLayer.player = nil
    }

    final class PlayerLayerNSView: NSView {
        let playerLayer = AVPlayerLayer()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            playerLayer.videoGravity = .resizeAspect
            layer?.addSublayer(playerLayer)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }
    }
}
