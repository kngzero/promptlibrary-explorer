import AVKit
import SwiftUI
import UniformTypeIdentifiers

/// The .plib page's state: which output is showing, and its player.
@MainActor
@Observable
final class PlibPageModel {
    let document: PlibDocument
    var outputIndex = 0 {
        didSet { if outputIndex != oldValue { preparePlayer() } }
    }
    @ObservationIgnored private(set) var player: AVPlayer?

    init(document: PlibDocument) {
        self.document = document
        preparePlayer()
    }

    var output: PlibDocument.Media? {
        document.outputs.indices.contains(outputIndex) ? document.outputs[outputIndex] : nil
    }

    func step(_ delta: Int) {
        let count = document.outputs.count
        guard count > 1 else { return }
        outputIndex = (outputIndex + delta + count) % count
    }

    func handleKey(_ keyCode: UInt16) -> Bool {
        switch keyCode {
        case KeyCode.leftArrow.rawValue where document.outputs.count > 1:
            step(-1)
            return true
        case KeyCode.rightArrow.rawValue where document.outputs.count > 1:
            step(1)
            return true
        case KeyCode.space.rawValue where player != nil && DevicePreviewService.shared.isRoutingPlayback:
            DevicePreviewService.shared.togglePlayback()
            return true
        case KeyCode.space.rawValue where player != nil:
            guard let player else { return false }
            if player.timeControlStatus == .playing { player.pause() } else { player.play() }
            return true
        default:
            return false
        }
    }

    func tearDown() {
        player?.pause()
    }

    private func preparePlayer() {
        player?.pause()
        guard document.mediaKind != .image, let url = output?.fileURL else {
            player = nil
            return
        }
        player = AVPlayer(url: url)
    }

    // MARK: Actions

    func saveOutput() {
        guard let output else { return }
        let base = document.url.deletingPathExtension().lastPathComponent
        let suffix = document.outputs.count > 1 ? " \(outputIndex + 1)" : ""
        let ext = output.fileExtension
        FilePageIO.save(
            suggestedName: "\(base)\(suffix).\(ext)",
            next: document.url,
            contentTypes: [UTType(filenameExtension: ext) ?? .data]
        ) {
            if let data = output.data { return data }
            if let url = output.fileURL { return try? Data(contentsOf: url) }
            return output.image.flatMap(FilePageIO.pngData)
        }
    }

    func saveReferences(report: @escaping (String, Bool) -> Void) {
        let references = document.references
        guard !references.isEmpty else { return }
        let base = document.url.deletingPathExtension().lastPathComponent
        FilePageIO.chooseFolder(
            next: document.url,
            message: "Choose a folder for the \(references.count) reference image\(references.count == 1 ? "" : "s") in \"\(document.fileName)\".",
            prompt: "Save"
        ) { folder in
            var written = 0
            for (index, reference) in references.enumerated() {
                let bytes = reference.data
                    ?? reference.fileURL.flatMap { try? Data(contentsOf: $0) }
                    ?? reference.image.flatMap(FilePageIO.pngData)
                guard let bytes else { continue }
                let ext = reference.data == nil && reference.fileURL == nil ? "png" : reference.fileExtension
                let target = folder.appendingPathComponent("\(base) reference \(index + 1).\(ext)")
                if (try? bytes.write(to: target, options: .withoutOverwriting)) != nil { written += 1 }
            }
            report(
                written > 0 ? "Saved \(written) reference image\(written == 1 ? "" : "s")" : "Couldn't save the references",
                written > 0
            )
        }
    }

    /// The web app takes the prompt through its handoff link; a hidden-prompt
    /// run has none, so the app opens and the file is shown to import there.
    var openInArtOfficialHelp: String {
        document.prompt.isEmpty
            ? "Opens Art Official on the web and shows this file in Finder: import it there with Import .plib"
            : "Opens Art Official on the web with this prompt in the prompt box. Add the references and settings there; nothing is generated until you press Generate."
    }

    func openInArtOfficial() {
        if let handoff = MetadataPanelView.artOfficialHandoffURL(prompt: document.prompt) {
            NSWorkspace.shared.open(handoff)
        } else {
            NSWorkspace.shared.open(ArtOfficialConfig.webAppURL)
            NSWorkspace.shared.activateFileViewerSelecting([document.url])
        }
    }
}

/// A .plib file (one Art Official generation): the output large on the stage
/// with its references underneath; the inspector holds the prompt and the
/// generation settings. Open in Art Official is the main action.
struct PlibPageView: View {
    @Environment(ExplorerViewModel.self) private var vm
    let model: PlibPageModel
    private var document: PlibDocument { model.document }

    var body: some View {
        FilePageScaffold(
            url: document.url,
            badge: "PLIB",
            badgeFontSize: 7,
            subtitle: document.subtitle,
            secondaryActions: [
                FilePageAction(title: "Save Output…", help: "Save the output file", isEnabled: model.output != nil, perform: model.saveOutput),
                FilePageAction(title: "Save References…", help: "Save the reference images", isEnabled: !document.references.isEmpty) {
                    model.saveReferences { message, ok in vm.showToast(message, type: ok ? .success : .error) }
                },
            ],
            primaryAction: FilePageAction(title: "Open in Art Official", help: model.openInArtOfficialHelp, perform: model.openInArtOfficial)
        ) {
            VStack(spacing: 14) {
                outputStage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .taskStage()
                if !document.references.isEmpty { referencesRow }
            }
        } inspector: {
            InspectorSection("Prompt", showsRule: false) {
                InspectorTextBox(
                    text: document.prompt,
                    placeholder: document.isBlind ? "Hidden prompt: this run was made with a preset that keeps its prompt private." : "No prompt in this file.",
                    height: 170
                )
            }
            .overlay(alignment: .topTrailing) {
                PageCopyButton(text: document.prompt, help: "Copy Prompt")
            }
            InspectorSection("Generation Settings") {
                if document.settingsRows.isEmpty {
                    Text("No settings recorded in this file.")
                        .font(.appCallout)
                        .foregroundStyle(Color.appMuted)
                } else {
                    InspectorFactsGrid(rows: document.settingsRows, labelWidth: 96)
                }
            }
            .overlay(alignment: .topTrailing) {
                if !document.settingsRows.isEmpty {
                    PageCopyButton(text: document.settingsText, help: "Copy Settings")
                        .padding(.top, 16)
                }
            }
            RawJSONSection(text: document.rawJSON)
        }
    }

    // MARK: Output

    @ViewBuilder
    private var outputStage: some View {
        ZStack {
            switch document.mediaKind {
            case .image:
                if let image = model.output?.image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(28)
                        .accessibilityLabel("The output")
                } else {
                    missingOutput
                }
            case .video where DevicePreviewService.shared.isRoutingPlayback, .audio where DevicePreviewService.shared.isRoutingPlayback:
                // Preview on Device: it plays on the device instead.
                DevicePlaybackCard()
                    .onAppear { model.tearDown() }
            case .video:
                if let player = model.player {
                    PlayerSurface(player: player)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(28)
                        .id(model.outputIndex)
                } else {
                    missingOutput
                }
            case .audio:
                if let player = model.player, let fileURL = model.output?.fileURL {
                    VStack(spacing: 18) {
                        AudioWaveform(url: fileURL)
                            .frame(maxWidth: 640, maxHeight: 180)
                        PlayerSurface(player: player, controlsStyle: .inline)
                            .frame(maxWidth: 640)
                            .frame(height: 48)
                    }
                    .padding(28)
                    .id(model.outputIndex)
                } else {
                    missingOutput
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topLeading) {
            StageTag(text: document.outputs.count > 1 ? "Output · \(model.outputIndex + 1) of \(document.outputs.count)" : "Output")
                .padding(14)
        }
        .overlay(alignment: .topTrailing) {
            if document.outputs.count > 1 {
                HStack(spacing: 6) {
                    Button { model.step(-1) } label: { Image(systemName: "chevron.left").font(.appIcon(11, weight: .semibold)) }
                        .buttonStyle(InspectorRoundButtonStyle(diameter: 28))
                        .help("Previous output (←)")
                    Button { model.step(1) } label: { Image(systemName: "chevron.right").font(.appIcon(11, weight: .semibold)) }
                        .buttonStyle(InspectorRoundButtonStyle(diameter: 28))
                        .help("Next output (→)")
                }
                .padding(12)
            }
        }
    }

    private var missingOutput: some View {
        VStack(spacing: 10) {
            Image(systemName: document.mediaKind == .audio ? "waveform" : document.mediaKind == .video ? "film" : "photo")
                .font(.system(size: 34, weight: .light))
            Text("The output isn't inside this file")
                .font(.appBody)
        }
        .foregroundStyle(Color.appMuted)
    }

    // MARK: References

    private var referencesRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("REFERENCES")
                    .font(.appSans(11, .bold))
                    .tracking(0.8)
                    .foregroundStyle(Color.appMuted)
                Text("\(document.references.count)")
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(document.references.indices, id: \.self) { index in
                        referenceCard(document.references[index], number: index + 1)
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func referenceCard(_ reference: PlibDocument.Media, number: Int) -> some View {
        HStack(spacing: 10) {
            Group {
                if let image = reference.image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                } else {
                    Rectangle().fill(Color.appPill)
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("@image\(number)")
                    .font(.appSans(12, .bold))
                    .foregroundStyle(Color.appPrimaryText)
                if let size = reference.pixelSize {
                    Text("\(Int(size.width)) × \(Int(size.height))")
                        .font(.appCaption)
                        .foregroundStyle(Color.appMuted)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 6)
        .padding(.leading, 6)
        .padding(.trailing, 14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.appSurface))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Reference \(number)")
    }
}

/// AVKit's player view (floating controls for video, inline for audio).
struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    var controlsStyle: AVPlayerViewControlsStyle = .floating

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = controlsStyle
        view.showsFullScreenToggleButton = controlsStyle == .floating
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
        view.controlsStyle = controlsStyle
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
    }
}

/// The waveform the browser draws for audio files.
private struct AudioWaveform: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "waveform")
                    .font(.system(size: 54, weight: .light))
                    .foregroundStyle(Color.appMuted)
            }
        }
        .task(id: url) {
            image = await ThumbnailService.shared.thumbnail(for: url, size: 1200)
        }
    }
}
