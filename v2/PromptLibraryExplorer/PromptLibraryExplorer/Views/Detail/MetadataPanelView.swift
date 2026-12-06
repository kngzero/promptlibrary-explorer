import AVKit
import ArtOfficialFormats
import SwiftUI

struct MetadataPanelView: View {
    @Environment(ExplorerViewModel.self) private var vm
    @State private var previewPaneRatio: CGFloat = 0.42
    @State private var dragStartPreviewRatio: CGFloat?
    @State private var previewVideoPlayer = AVPlayer()

    private let dividerHeight: CGFloat = 12
    private let minimumPreviewHeight: CGFloat = 150
    private let minimumMetadataHeight: CGFloat = 220

    var body: some View {
        Group {
            if let entry = vm.selectedPromptEntry {
                // v2 (Main artboard): no header bar; the preview leads, the
                // details scroll under it, and the one primary action is pinned
                // at the bottom.
                VStack(spacing: 0) {
                    GeometryReader { geometry in
                        detailSplitView(entry: entry, availableHeight: geometry.size.height)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if let handoff = Self.artOfficialHandoffURL(prompt: entry.prompt) {
                        Button {
                            NSWorkspace.shared.open(handoff)
                        } label: {
                            Text("Open prompt in Art Official").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(AppPrimaryButtonStyle(verticalPadding: 13))
                        .help("Opens app.artofficial.world with this prompt in the prompt box. Nothing is generated until you press Generate there.")
                        .padding(14)
                    }
                }
            } else {
                VStack(spacing: AppSpacing.md) {
                    Image(systemName: "sidebar.right")
                        .font(.appIcon(32))
                        .foregroundStyle(Color.appMuted.opacity(0.5))
                    Text("Select an item to view details")
                        .font(.appCaption)
                        .foregroundStyle(Color.appMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.appBackground)
        // The lightbox has its own player; keep the preview player from playing
        // underneath it (which would double the audio).
        .onChange(of: vm.lightboxOpen) { _, isOpen in
            if isOpen {
                previewVideoPlayer.pause()
            }
        }
        .onChange(of: vm.selectedPromptEntry?.sourcePath) { _, _ in
            previewVideoPlayer.pause()
        }
        .onDisappear {
            clearPreviewVideoPlayer()
        }
        .sheet(isPresented: Binding(
            get: { vm.metadataEditorPath != nil },
            set: { if !$0 { vm.metadataEditorPath = nil } }
        )) {
            if let path = vm.metadataEditorPath {
                MetadataEditorView(
                    filePath: path,
                    existingEntry: vm.selectedPromptEntry
                )
                .environment(vm)
            }
        }
    }

    @ViewBuilder
    private func detailSplitView(entry: PromptEntry, availableHeight: CGFloat) -> some View {
        if vm.previewPaneCollapsed {
            // Preview hidden — full height metadata
            metadataPane(entry: entry)
                .frame(maxHeight: .infinity)
        } else {
            let previewHeight = resolvedPreviewHeight(for: availableHeight)
            let metadataHeight = max(0, availableHeight - previewHeight - dividerHeight)

            VStack(spacing: 0) {
                previewPane(entry: entry)
                    .frame(height: previewHeight)

                resizeDivider(totalHeight: availableHeight)

                metadataPane(entry: entry)
                    .frame(height: metadataHeight)
            }
        }
    }

    @ViewBuilder
    private func previewPane(entry: PromptEntry) -> some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous)
                    .fill(Color.appSurface)

                if DevicePreviewService.shared.isRoutingPlayback, entry.videoURL != nil || entry.audioURL != nil {
                    // Preview on Device: it plays on the device instead.
                    DevicePlaybackCard(compact: true)
                } else if let videoURL = entry.videoURL {
                    VideoPlayerSurface(
                        player: previewVideoPlayer,
                        allowsPictureInPicturePlayback: false
                    )
                        .clipShape(RoundedRectangle(cornerRadius: AppRadius.lg))
                        .padding(AppSpacing.lg)
                        .task(id: videoURL.standardizedFileURL.path) {
                            preparePreviewVideoPlayer(for: videoURL)
                        }
                        .onDisappear {
                            clearPreviewVideoPlayer()
                        }
                } else if let audioURL = entry.audioURL {
                    AudioPlayerView(
                        player: previewVideoPlayer,
                        fileName: URL(fileURLWithPath: entry.sourcePath ?? audioURL.path).lastPathComponent
                    )
                        .frame(maxWidth: 420)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(AppSpacing.lg)
                        .task(id: audioURL.standardizedFileURL.path) {
                            preparePreviewVideoPlayer(for: audioURL)
                        }
                        .onDisappear {
                            clearPreviewVideoPlayer()
                        }
                } else if let firstImage = entry.images.first {
                    Image(nsImage: firstImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: AppRadius.lg))
                        .padding(AppSpacing.lg)
                        .overlay(alignment: .topLeading) {
                            if let path = entry.sourcePath, EditController.shared.isEdited(path) {
                                EditedBadge().padding(AppSpacing.xl)
                            }
                        }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "photo")
                            .font(.appIcon(28))
                            .foregroundStyle(Color.appMuted.opacity(0.7))
                        Text("No preview available")
                            .font(.appCaption)
                            .foregroundStyle(Color.appMuted)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 14)
            .padding(.top, 14)
        }
    }

    /// Whether this entry is a supported media file for metadata embedding.
    private func isEmbeddableMetadataFile(_ entry: PromptEntry) -> Bool {
        guard let path = entry.sourcePath else { return false }
        return vm.isEmbeddableMetadataFile(path)
    }

    @ViewBuilder
    private func metadataPane(entry: PromptEntry) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                // v2 top: name and facts, the prompt, Model / Aspect / Source, tags.
                titleBlock(entry: entry)
                if !entry.prompt.isEmpty { promptCard(entry: entry) }
                keyRows(entry: entry)
                if let path = entry.sourcePath, entry.fileMetadata != nil { tagChips(path: path) }

                // View ▸ Histogram expands or collapses it.
                if let path = entry.sourcePath, FileHelpers.isImageFile(URL(fileURLWithPath: path).lastPathComponent) {
                    DetailsHistogramSection(path: path)
                }

                if let document = entry.artOfficialDocument, let path = entry.sourcePath {
                    ArtOfficialDocumentDetailView(document: document, fileURL: URL(fileURLWithPath: path))
                        .id(path)
                }

                // Tools for this file type, ending with Open With (Views/Detail/ToolsDetailCard.swift).
                if let path = entry.sourcePath, entry.artOfficialDocument == nil {
                    ToolsDetailCard(entry: entry, path: path)
                }

                if entry.comfyWorkflowJSON != nil || entry.comfyPromptJSON != nil {
                    detailCard(title: "ComfyUI Workflow") {
                        ComfyWorkflowSection(entry: entry)
                    }
                }

                // Prompt Builder, Lineage, Re-run in ComfyUI, Send to ComfyUI (Views/Prompts).
                PromptWorkflowDetailCard(entry: entry)

                if entry.generationInfo.model != "N/A" {
                    detailCard(title: "Generation Info") {
                        GenerationInfoGrid(info: entry.generationInfo, pixelSize: entry.fileMetadata?.pixelSize)
                    }
                }

                if let meta = entry.fileMetadata {
                    // Rating, pin, flag, Finder label and tags: one collapsible card.
                    if let path = entry.sourcePath {
                        detailCard(title: "Rating & Tags") {
                            ratingAndTagsRows(path: path)
                        }
                    }

                    if let path = entry.sourcePath, VisualSearchEligibility.isVisual(path) {
                        detailCard(title: "Dominant Colours") {
                            DominantColorsSection(path: path)
                                .id(path)
                        }
                    }

                    // Version stack, text in image and suggested tags (Views/Stacks).
                    if let path = entry.sourcePath {
                        ImageAnalysisDetailsSection(path: path)
                            .id(path)
                    }

                    fileInfoCard(meta, path: entry.sourcePath)

                    if !entry.embeddedMetadata.isEmpty {
                        embeddedMetadataCard(entry.embeddedMetadata)
                    }
                }

                if !entry.referenceImages.isEmpty {
                    detailCard(title: "Reference Images") {
                        HStack(spacing: AppSpacing.md) {
                            ForEach(Array(entry.referenceImages.enumerated()), id: \.offset) { index, img in
                                referenceImageThumbnail(
                                    img,
                                    index: index,
                                    fileName: entry.fileMetadata?.fileName ?? "image"
                                )
                            }
                        }
                    }
                }

                if let analysis = entry.analysis {
                    let segments = analysis.segments
                    if !segments.isEmpty {
                        ForEach(segments, id: \.key) { seg in
                            AnalysisCard(
                                label: seg.label,
                                key: seg.key,
                                value: seg.value,
                                onSaveSnippet: {
                                    saveSnippet(text: seg.value, category: seg.label, title: seg.label)
                                }
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 14)
        }
    }

    @ViewBuilder
    private func resizeDivider(totalHeight: CGFloat) -> some View {
        // v2: no rule, just a grab handle; drag to resize the preview.
        Capsule()
            .fill(Color.appDash)
            .frame(width: 34, height: 3)
            .frame(maxWidth: .infinity)
        .frame(height: dividerHeight)
        .background(Color.clear)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dragStartPreviewRatio == nil {
                        dragStartPreviewRatio = previewPaneRatio
                    }

                    let startRatio = dragStartPreviewRatio ?? previewPaneRatio
                    let startHeight = startRatio * totalHeight
                    let candidateHeight = startHeight + value.translation.height
                    let bounds = previewHeightBounds(for: totalHeight)
                    let clampedHeight = min(max(candidateHeight, bounds.lowerBound), bounds.upperBound)
                    previewPaneRatio = clampedHeight / max(totalHeight, 1)
                }
                .onEnded { _ in
                    dragStartPreviewRatio = nil
                }
        )
    }

    private func resolvedPreviewHeight(for totalHeight: CGFloat) -> CGFloat {
        let bounds = previewHeightBounds(for: totalHeight)
        let preferredHeight = previewPaneRatio * totalHeight
        return min(max(preferredHeight, bounds.lowerBound), bounds.upperBound)
    }

    private func previewHeightBounds(for totalHeight: CGFloat) -> ClosedRange<CGFloat> {
        let effectiveHeight = max(totalHeight - dividerHeight, 1)
        let minimumPreview = min(minimumPreviewHeight, effectiveHeight * 0.65)
        let minimumMetadata = min(minimumMetadataHeight, max(0, effectiveHeight - minimumPreview))
        let maximumPreview = max(minimumPreview, effectiveHeight - minimumMetadata)
        return minimumPreview...maximumPreview
    }

    // MARK: - v2 top section

    /// app.artofficial.world with the prompt in its prompt box (the web app's
    /// handoff, `?from=explorer&prompt=…`; it keeps 6,000 characters). Nil for
    /// a file with no prompt.
    static func artOfficialHandoffURL(prompt: String) -> URL? {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var components = URLComponents(url: ArtOfficialConfig.webAppURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "from", value: "explorer"),
            URLQueryItem(name: "prompt", value: String(text.prefix(6000))),
        ]
        return components?.url
    }

    /// File name, then "2048 × 2560 · 6.1 MB · Nov 21, 2026".
    private func titleBlock(entry: PromptEntry) -> some View {
        let meta = entry.fileMetadata
        var facts: [String] = []
        if let meta {
            if let w = meta.width, let h = meta.height { facts.append("\(w) × \(h)") }
            if let duration = meta.duration { facts.append(formatDuration(duration)) }
            if let size = meta.fileSize { facts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
            if let date = meta.modifiedDate { facts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        }
        let name = meta?.fileName ?? entry.sourcePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Untitled"
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .font(.appSans(14, .bold))
                    .foregroundStyle(Color.appPrimaryText)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                if !facts.isEmpty {
                    Text(facts.joined(separator: " · "))
                        .font(.appSans(12))
                        .foregroundStyle(Color.appSecondaryText)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Button {
                vm.togglePreviewPane()
            } label: {
                Image(systemName: vm.previewPaneCollapsed ? "eye.slash" : "eye")
                    .font(.appIcon(12, weight: .semibold))
            }
            .buttonStyle(AppIconButtonStyle(width: 28, height: 28, cornerRadius: 14, showsRestingChrome: false))
            .help(vm.previewPaneCollapsed ? "Show Preview" : "Hide Preview")
            .accessibilityLabel(vm.previewPaneCollapsed ? "Show Preview" : "Hide Preview")
        }
    }

    /// The design's prompt card: eyebrow, copy, the words.
    private func promptCard(entry: PromptEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                SettingsEyebrow("Prompt")
                Spacer(minLength: 0)
                PromptExportMenu(entry: entry, title: "Copy As") { formatName in
                    vm.showToast("Copied as \(formatName)", type: .success)
                }
                Button {
                    saveSnippet(text: entry.prompt, category: "Prompts")
                } label: {
                    Image(systemName: "text.badge.star").font(.appIcon(12, weight: .semibold))
                }
                .buttonStyle(AppIconButtonStyle(width: 28, height: 28, cornerRadius: 14, showsRestingChrome: false))
                .help("Save as Snippet")
                .accessibilityLabel("Save as Snippet")
                Button {
                    ClipboardService.copyString(entry.prompt)
                    vm.showToast("Prompt copied", type: .success)
                } label: {
                    Image(systemName: "doc.on.doc").font(.appIcon(12, weight: .semibold))
                }
                .buttonStyle(AppIconButtonStyle(width: 28, height: 28, cornerRadius: 14))
                .help("Copy Prompt")
                .accessibilityLabel("Copy Prompt")
            }
            Text(entry.prompt)
                .font(.appSans(13))
                .lineSpacing(3)
                .foregroundStyle(Color.appPrimaryText.opacity(0.92))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous).fill(Color.appSurface))
    }

    /// Model / Aspect / Source, label left and value right of a fixed column.
    @ViewBuilder
    private func keyRows(entry: PromptEntry) -> some View {
        let info = entry.generationInfo
        let rows: [(String, String)] = [
            info.model != "N/A" ? ("Model", info.displayModel) : nil,
            aspectText(entry: entry).map { ("Aspect", $0) },
            sourceText(entry: entry).map { ("Source", $0) },
        ].compactMap { $0 }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows, id: \.0) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(row.0)
                            .font(.appSans(12))
                            .foregroundStyle(Color.appMuted)
                            .frame(width: 58, alignment: .leading)
                        Text(row.1)
                            .font(.appSans(12, .semibold))
                            .foregroundStyle(Color.appPrimaryText)
                            .lineLimit(2)
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                    }
                }
                if let note = info.modelRetirementNote {
                    Text(note).font(.appCaption).foregroundStyle(Color.appMuted)
                }
            }
        }
    }

    /// "4:5 · 2K" from the pixels (and the stated resolution when there is one).
    private func aspectText(entry: PromptEntry) -> String? {
        var parts: [String] = []
        if let pixels = entry.fileMetadata?.pixelSize, let ratio = AspectRatioLabel.label(width: pixels.width, height: pixels.height) {
            parts.append(ratio)
            let long = max(pixels.width, pixels.height)
            if long >= 3800 { parts.append("4K") } else if long >= 1900 { parts.append("2K") } else if long >= 950 { parts.append("1K") }
        } else if entry.generationInfo.aspectRatio != .notAvailable {
            parts.append(entry.generationInfo.aspectRatio.rawValue)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Where the prompt came from, as well as the file can say.
    private func sourceText(entry: PromptEntry) -> String? {
        let name = (entry.sourcePath ?? "").lowercased()
        if name.hasSuffix(".plib") { return "Art Official · .plib" }
        if name.hasSuffix(".aoe") { return "Art Official · .aoe" }
        if entry.artOfficialDocument != nil { return "Art Official" }
        if entry.comfyWorkflowJSON != nil || entry.comfyPromptJSON != nil { return "ComfyUI" }
        if ArtOfficialModels.model(for: entry.generationInfo.model) != nil { return "Art Official" }
        let software = entry.embeddedMetadata.first {
            ["software", "generator", "creator tool", "application"].contains($0.label.lowercased())
        }
        let value = software?.value.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }

    /// The file's tags as chips, then "+ Tag".
    private func tagChips(path: String) -> some View {
        let tags = vm.tagsForFile(at: path)
        return HStack(spacing: 6) {
            ForEach(tags.prefix(6)) { tag in
                Text(tag.name)
                    .font(.appSans(11, .semibold))
                    .foregroundStyle(Color.appPrimaryText)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Capsule().fill(Color.appElevatedSurface))
            }
            if tags.count > 6 {
                Text("+\(tags.count - 6)").font(.appSans(11, .semibold)).foregroundStyle(Color.appMuted)
            }
            Menu {
                TagAssignmentMenu(paths: [path])
            } label: {
                Text("+ Tag")
                    .font(.appSans(11, .semibold))
                    .foregroundStyle(Color.appPrimaryText)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Capsule().fill(Color.appElevatedSurface))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Assign Tags")
            Spacer(minLength: 0)
        }
    }

    /// Saves `text` to the snippet library and confirms with a toast.
    /// Flags / labels the file shown here (one undo step).
    private func applyCull(_ action: CullAction, to path: String) {
        guard let item = vm.listingSourceContents.first(where: { $0.path == path }) else { return }
        vm.apply(action, to: [item])
    }

    private func saveSnippet(text: String, category: String, title: String = "") {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let snippet = SnippetService.shared.add(title: title, text: trimmed, category: category)
        vm.showToast("Saved snippet \"\(snippet.title)\"", type: .success)
    }

    /// The hairline between the Rating & Tags card's rows.
    private var ratingDivider: some View {
        Rectangle()
            .fill(Color.appLine)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    /// Rating (and pin), flag, Finder label and tags for the file shown.
    private func ratingAndTagsRows(path: String) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack {
                Text("Rating")
                    .font(.appCalloutEmphasis)
                    .foregroundStyle(Color.appMuted)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
                Spacer()

                // Favorite toggle
                Button {
                    vm.toggleFavorite(path: path)
                } label: {
                    Image(systemName: vm.isFavorite(path: path) ? "pin.fill" : "pin")
                        .font(.appCallout)
                }
                .buttonStyle(
                    AppIconButtonStyle(
                        width: 24,
                        height: 24,
                        cornerRadius: AppRadius.sm,
                        showsRestingChrome: false,
                        restingForeground: vm.isFavorite(path: path) ? Color.favoriteGoldText : Color.appMuted
                    )
                )
                .help(vm.isFavorite(path: path) ? "Unpin" : "Pin")
                .accessibilityLabel(vm.isFavorite(path: path) ? "Unpin" : "Pin")

                StarRatingView(rating: vm.rating(for: path), size: 16) { newRating in
                    vm.setRating(newRating, for: path)
                }
            }
            // Every row the same height (the flag control is the tallest).
            .frame(minHeight: RatingRowMetrics.height)

            ratingDivider

            // Flag & Finder label: side by side when they fit, else the control
            // goes under its label (a narrow details pane used to clip them).
            adaptiveRow("Flag") {
                FlagSegmentedControl(flag: vm.flag(for: path)) { flag in
                    applyCull(.flag(flag), to: path)
                }
            }

            ratingDivider

            adaptiveRow("Label") {
                LabelSwatchRow(label: FinderLabel(labelNumber: vm.labelNumber(for: path))) { label in
                    applyCull(.label(label), to: path)
                }
            }

            // Tags
            let fileTags = vm.tagsForFile(at: path)
            if !fileTags.isEmpty || !vm.allTags.isEmpty {
                ratingDivider
                HStack(spacing: AppSpacing.sm) {
                    Text("Tags")
                        .font(.appCalloutEmphasis)
                        .foregroundStyle(Color.appMuted)
                        .lineLimit(1)
                        .fixedSize()
                        .layoutPriority(1)

                    TagPillsView(tags: fileTags)

                    Spacer()

                    Menu {
                        TagAssignmentMenu(paths: [path])
                    } label: {
                        Image(systemName: "plus.circle")
                            .font(.appCaption)
                            .foregroundStyle(Color.appMuted)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Assign Tags")
                    .accessibilityLabel("Assign Tags")
                }
                .frame(minHeight: RatingRowMetrics.height)
            }
        }
    }

    private func adaptiveRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        let control = control()
        let label = Text(title)
            .font(.appCalloutEmphasis)
            .foregroundStyle(Color.appMuted)
            .lineLimit(1)
            .fixedSize()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: AppSpacing.sm) {
                label
                Spacer(minLength: AppSpacing.sm)
                control.fixedSize()
            }
            .frame(minHeight: RatingRowMetrics.height)
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                label
                control
            }
        }
    }

    private enum RatingRowMetrics {
        static let height: CGFloat = 40
    }

    // MARK: - Card wrapper (shared with Lightbox style)

    private func detailCard(title: String?, collapsible: Bool = true, @ViewBuilder content: () -> some View) -> some View {
        let content = content()
        return DetailCard(title: title, collapsible: collapsible) { content }
    }

    // MARK: - File Info Card

    @ViewBuilder
    private func fileInfoCard(_ meta: FileMetadata, path: String? = nil) -> some View {
        detailCard(title: "File Info") {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                fileInfoRow(label: "Type", value: meta.fileType)
                // Capture date (says Captured / Created / Modified) and location (Views/Timeline).
                if let path {
                    CaptureDateInfoRows(path: path)
                        .id(path)
                }
            if let w = meta.width, let h = meta.height {
                fileInfoRow(label: "Dimensions", value: "\(w) x \(h)")
            }
            if let duration = meta.duration {
                fileInfoRow(label: "Duration", value: formatDuration(duration))
            }
            if let date = meta.modifiedDate {
                fileInfoRow(label: "Modified", value: date.formatted(date: .abbreviated, time: .shortened))
            }
                if let size = meta.fileSize {
                    fileInfoRow(label: "Size", value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                }
            }
        }
    }

    @ViewBuilder
    private func embeddedMetadataCard(_ fields: [PromptMetadataField]) -> some View {
        detailCard(title: "Embedded Metadata") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(fields.enumerated()), id: \.offset) { index, field in
                    VStack(alignment: .leading, spacing: AppSpacing.xs) {
                        HStack(alignment: .top, spacing: AppSpacing.md) {
                            Text(field.label)
                                .font(.appIcon(11, weight: .medium))
                                .foregroundStyle(Color.appMuted)
                            Spacer()
                            Button {
                                ClipboardService.copyString(field.value)
                                vm.showToast("\(field.label) copied", type: .success)
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.appCaption)
                            }
                            .buttonStyle(AppIconButtonStyle(width: 22, height: 22, cornerRadius: AppRadius.sm, showsRestingChrome: false))
                            .help("Copy \(field.label)")
                            .accessibilityLabel("Copy \(field.label)")
                        }

                        Text(field.value)
                            .font(.appCaption)
                            .foregroundStyle(Color.appPrimaryText)
                            .textSelection(.enabled)
                    }

                    if index < fields.count - 1 {
                        Divider().background(Color.appBorder.opacity(0.5))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func fileInfoRow(label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            Text(label)
                .font(.appCaption)
                .foregroundStyle(Color.appMuted)
                .frame(width: 70, alignment: .leading)
            Text(value)
                .font(.appCaption)
                .foregroundStyle(Color.appPrimaryText)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func referenceImageThumbnail(_ image: NSImage, index: Int, fileName: String) -> some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 60, height: 60)
            .clipped()
            .cornerRadius(AppRadius.sm)
            .contextMenu {
                Button("Copy Reference Image") {
                    ClipboardService.copyImage(image)
                    vm.showToast("Reference image copied", type: .success)
                }

                Button("Save Reference Image…") {
                    saveReferenceImage(image, index: index, fileName: fileName)
                }
            }
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = duration >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
        formatter.unitsStyle = .positional
        formatter.zeroFormattingBehavior = [.pad]
        return formatter.string(from: duration) ?? "\(Int(duration.rounded()))s"
    }

    private func preparePreviewVideoPlayer(for url: URL) {
        let assetURL = (previewVideoPlayer.currentItem?.asset as? AVURLAsset)?.url.standardizedFileURL
        let targetURL = url.standardizedFileURL

        if assetURL != targetURL {
            previewVideoPlayer.replaceCurrentItem(with: AVPlayerItem(url: targetURL))
        }

        previewVideoPlayer.actionAtItemEnd = .pause
        previewVideoPlayer.pause()
    }

    private func clearPreviewVideoPlayer() {
        previewVideoPlayer.pause()
        previewVideoPlayer.replaceCurrentItem(with: nil)
    }

    private func saveReferenceImage(_ image: NSImage, index: Int, fileName: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(exportBaseName(from: fileName))-reference-\(index + 1).png"
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try writePNGImage(image, to: url)
            vm.showToast("Reference image saved", type: .success)
        } catch {
            vm.showToast("Failed to save reference image: \(error.localizedDescription)", type: .error)
        }
    }

    private func exportBaseName(from fileName: String) -> String {
        let trimmedName = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = trimmedName.isEmpty ? "image" : trimmedName
        let baseName = (candidate as NSString).deletingPathExtension
        return baseName.isEmpty ? candidate : baseName
    }

    private func writePNGImage(_ image: NSImage, to url: URL) throws {
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:])
        else {
            throw CocoaError(.fileWriteUnknown)
        }

        try pngData.write(to: url)
    }
}

// MARK: - Analysis Card (shared style between explorer sidebar and lightbox)

struct AnalysisCard: View {
    let label: String
    let key: String
    let value: String
    var onSaveSnippet: (() -> Void)?

    @State private var isExpanded = false

    /// Decorative tint for the card fill and stroke.
    private var accentColor: Color {
        Color.segment(forAnalysisKey: key) ?? .appMuted
    }

    /// Text-safe variant for the heading label and glyph.
    private var labelColor: Color {
        Color.segmentText(forAnalysisKey: key) ?? .appMuted
    }

    private var iconName: String {
        switch key {
        case "fullPrompt": return "text.alignleft"
        case "shortDescription": return "text.justify.left"
        case "subject": return "person.fill"
        case "subjectPose": return "bolt.fill"
        case "composition": return "mappin.and.ellipse"
        case "artStyle": return "paintbrush.fill"
        case "cameraSettings": return "camera.fill"
        case "lighting": return "sun.max.fill"
        case "colorPalette": return "paintpalette.fill"
        case "mood": return "face.smiling"
        default: return "doc.text"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: iconName)
                    .font(.appCaption)
                    .foregroundStyle(labelColor)
                Text(label)
                    .font(.appHeadline)
                    .foregroundStyle(labelColor)
                Spacer()
                if let onSaveSnippet {
                    Button(action: onSaveSnippet) {
                        Image(systemName: "text.badge.star")
                            .font(.appCaption)
                    }
                    .buttonStyle(AppIconButtonStyle(width: 22, height: 22, cornerRadius: AppRadius.sm, showsRestingChrome: false))
                    .help("Save Segment as Snippet")
                    .accessibilityLabel("Save \(label) as Snippet")
                }
                Button {
                    ClipboardService.copyString(value)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.appCaption)
                }
                .buttonStyle(AppIconButtonStyle(width: 22, height: 22, cornerRadius: AppRadius.sm, showsRestingChrome: false))
                .help("Copy \(label)")
                .accessibilityLabel("Copy \(label)")
            }
            Text(value)
                .font(.appBody)
                .foregroundStyle(Color.appPrimaryText.opacity(0.85))
                .lineLimit(isExpanded ? nil : 3)
                .textSelection(.enabled)
                .onTapGesture { isExpanded.toggle() }
        }
        .padding(AppSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: AppRadius.lg)
                .fill(Color.appSurface)
                .overlay {
                    RoundedRectangle(cornerRadius: AppRadius.lg)
                        .fill(accentColor.opacity(0.14))
                }
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppRadius.lg)
                .strokeBorder(accentColor.opacity(0.22), lineWidth: 1)
        )
    }
}

// MARK: - ComfyUI Workflow

/// Copy / save actions for the raw ComfyUI graphs embedded in a PNG, plus a
/// node-count summary parsed once per file.
private struct ComfyWorkflowSection: View {
    @Environment(ExplorerViewModel.self) private var vm
    let entry: PromptEntry

    @State private var summary: String?

    /// The UI workflow loads straight into ComfyUI; the API graph is the fallback.
    private var primaryJSON: String? { entry.comfyWorkflowJSON ?? entry.comfyPromptJSON }
    private var primaryKind: String { entry.comfyWorkflowJSON != nil ? "Workflow" : "API Prompt" }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.appCallout)
                    .foregroundStyle(Color.appAccent)
                Text(summary ?? "Embedded ComfyUI graph")
                    .font(.appCallout)
                    .foregroundStyle(Color.appPrimaryText)
                    .lineLimit(2)
            }

            HStack(spacing: AppSpacing.sm) {
                Button {
                    copy(primaryJSON, label: primaryKind)
                } label: {
                    Label("Copy \(primaryKind) JSON", systemImage: "doc.on.doc")
                        .font(.appCaption)
                }
                .buttonStyle(AppLabeledButtonStyle(height: 24, horizontalPadding: AppSpacing.md))

                Menu {
                    if let workflow = entry.comfyWorkflowJSON {
                        Button("Save Workflow as .json…") { save(workflow, suffix: "workflow") }
                    }
                    if let prompt = entry.comfyPromptJSON {
                        Button("Save API Prompt as .json…") { save(prompt, suffix: "api") }
                    }
                    if entry.comfyWorkflowJSON != nil, entry.comfyPromptJSON != nil {
                        Divider()
                        Button("Copy API Prompt JSON") { copy(entry.comfyPromptJSON, label: "API Prompt") }
                    }
                } label: {
                    Label("Save as .json…", systemImage: "square.and.arrow.down")
                        .font(.appCaption)
                } primaryAction: {
                    if let primaryJSON {
                        save(primaryJSON, suffix: entry.comfyWorkflowJSON != nil ? "workflow" : "api")
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .foregroundStyle(Color.appMuted)
            }
        }
        .task(id: entry.sourcePath) {
            let workflow = entry.comfyWorkflowJSON
            let prompt = entry.comfyPromptJSON
            summary = await Task.detached(priority: .utility) {
                Self.summarize(workflowJSON: workflow, promptJSON: prompt)
            }.value
        }
    }

    private func copy(_ json: String?, label: String) {
        guard let json else { return }
        ClipboardService.copyString(json)
        vm.showToast("ComfyUI \(label) JSON copied", type: .success)
    }

    private func save(_ json: String, suffix: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        let base = ((entry.fileMetadata?.fileName ?? entry.sourcePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "comfyui") as NSString)
            .deletingPathExtension
        panel.nameFieldStringValue = "\(base)-\(suffix).json"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(Self.prettyPrinted(json).utf8).write(to: url, options: .atomic)
            vm.showToast("Saved \(url.lastPathComponent)", type: .success)
        } catch {
            vm.showToast("Couldn't save JSON: \(error.localizedDescription)", type: .error)
        }
    }

    nonisolated private static func prettyPrinted(_ json: String) -> String {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .withoutEscapingSlashes]),
              let string = String(data: pretty, encoding: .utf8)
        else { return json }
        return string
    }

    /// "12 nodes · KSampler, CheckpointLoaderSimple, …" from either graph shape.
    nonisolated private static func summarize(workflowJSON: String?, promptJSON: String?) -> String? {
        var classTypes: [String] = []
        if let workflowJSON, let data = workflowJSON.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let nodes = object["nodes"] as? [[String: Any]] {
            classTypes = nodes.compactMap { $0["type"] as? String }
        } else if let promptJSON, let data = promptJSON.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            classTypes = object.values.compactMap { ($0 as? [String: Any])?["class_type"] as? String }
        }
        guard !classTypes.isEmpty else { return nil }

        let samplers = classTypes.filter { $0.localizedCaseInsensitiveContains("sampler") }.count
        let loras = classTypes.filter { $0.localizedCaseInsensitiveContains("lora") }.count
        var parts = ["\(classTypes.count) node\(classTypes.count == 1 ? "" : "s")"]
        if samplers > 0 { parts.append("\(samplers) sampler\(samplers == 1 ? "" : "s")") }
        if loras > 0 { parts.append("\(loras) LoRA loader\(loras == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Reusable Components (kept for backward compat if needed elsewhere)

struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.appCaptionEmphasis)
            .foregroundStyle(Color.appMuted)
            .textCase(.uppercase)
    }
}

struct LabeledRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            Text(label)
                .font(.appCaption)
                .foregroundStyle(Color.appMuted)
                .frame(width: 70, alignment: .leading)
            Text(value)
                .font(.appCaption)
                .foregroundStyle(Color.appPrimaryText)
                .textSelection(.enabled)
        }
    }
}
