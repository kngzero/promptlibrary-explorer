import AVKit
import ArtOfficialFormats
import SwiftUI

/// The Online Library page: the signed-in user's generations from
/// app.artofficial.world, for the source picked in the sidebar's Online Library
/// section. It sits over the content and details columns and mirrors them: a
/// thumbnail grid with its own size slider (shared with the browser), and a
/// Details column with a preview and cards. Space or Return opens the full-size
/// preview, the arrows move through the items, Done or Esc goes back.
///
/// Read-only: select and download (images, reference images, or .plib), or back
/// up everything new into the download folder. Nothing online is changed.
struct OnlineLibraryPageView: View {
    let source: OnlineLibraryFilter
    /// The details column's width, so the page's columns line up with the browser's.
    let detailWidth: CGFloat

    @Bindable private var account = ArtOfficialAccount.shared
    @Bindable private var library = OnlineLibraryStore.shared
    @Environment(ExplorerViewModel.self) private var explorer

    var body: some View {
        // The full-size preview is a window-wide lightbox (OnlineLibraryLightbox),
        // mounted beside the browser's own in MainContentView.
        // v2: two panels on the ground, 10pt apart.
        HStack(spacing: 10) {
            // The grid sits straight on the ground (no panel frame), like the browser.
            OnlineLibraryGridColumn(source: source)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if detailWidth > 0 {
                // Lines up with the details panel it covers (5 + 10 pt of ground around it).
                OnlineLibraryDetailColumn()
                    .frame(width: max(285, detailWidth - 15))
                    .v2Panel()
            }
        }
        .padding(.leading, 5)
        .padding(.trailing, 10)
        .padding(.bottom, 10)
        .padding(.top, 8)
        .background(Color.appGround)
        // A local folder picked in the sidebar goes back to the browser.
        .onChange(of: explorer.selectedFolderPath) { _, _ in library.closePage() }
        .onChange(of: account.isSignedIn) { _, signedIn in
            if !signedIn { library.closePage() }
        }
        .task {
            // The plan decides whether .plib downloads are offered.
            if account.profile == nil { await account.refreshProfile() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Online Library")
    }
}

// MARK: - Grid column

private struct OnlineLibraryGridColumn: View {
    let source: OnlineLibraryFilter

    @Bindable private var library = OnlineLibraryStore.shared
    @Environment(ExplorerViewModel.self) private var explorer

    private let spacing: CGFloat = 10
    private let padding: CGFloat = 20
    /// The filter row's width; below 760 pt the folder and Favorites chips
    /// show their icons only.
    @State private var toolbarWidth: CGFloat = 1000
    private var compactChips: Bool { toolbarWidth < 760 }

    /// The browser's base tile size (its thumbnail slider): 112…400 pt. Like the
    /// browser, the slider sets how many columns fit; the tiles then stretch so
    /// each row fills the width.
    private var baseCellWidth: CGFloat { 80 + CGFloat(explorer.thumbnailSize) * 32 + 8 }

    var body: some View {
        VStack(spacing: 0) {
            header
            toolbar
            grid
            footer
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: AppSpacing.md) {
            VStack(alignment: .leading, spacing: 6) {
                V2DisplayTitle(text: source == .all ? "Online Library" : library.title(for: source))
                // Re-read each minute so "updated 2 min ago" stays true.
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(countText(now: context.date))
                        .font(.appCallout.monospacedDigit())
                        .foregroundStyle(Color.appMuted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: AppSpacing.md)

            // Sized to their labels: the pill style otherwise takes the row's spare width.
            if !library.selection.isEmpty {
                Button("Deselect") { library.selection = [] }
                    .buttonStyle(AppLabeledButtonStyle(height: 32))
                    .fixedSize()
                    .help("Deselect All (⌥⌘A, or Esc)")
            } else {
                Button("Select all") { library.selectAll() }
                    .buttonStyle(AppLabeledButtonStyle(height: 32))
                    .fixedSize()
                    .disabled(library.items.isEmpty)
            }

            Menu {
                Button("Back Up All New") { library.backUpAllNew() }
                    .disabled(library.isDownloading)
                Divider()
                Button("Show Save Folder in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([library.destination])
                }
                Button("Change Save Folder…") { explorer.openSettings() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.appIcon(13, weight: .semibold))
                    .foregroundStyle(Color.appPrimaryText)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.appElevatedSurface))
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Back up all new, save folder")
            .accessibilityLabel("More")

            Button {
                Task { await library.reload() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.appIcon(13, weight: .semibold))
            }
            .buttonStyle(AppIconButtonStyle(width: 32, height: 32, cornerRadius: 16))
            .help("Refresh")
            .accessibilityLabel("Refresh")
            .disabled(library.isLoading)

            // Esc is owned by the key monitor (no key equivalent here).
            Button("Done") { library.closePage() }
                .buttonStyle(AppLabeledButtonStyle(height: 32))
                .fixedSize()
                .help("Back to the browser (Esc)")
        }
        .padding(.horizontal, padding)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    /// Media switch, search and folder chip, as on the web.
    private var toolbar: some View {
        HStack(spacing: 10) {
            V2Segmented(
                options: OnlineLibraryMedia.allCases,
                selection: $library.media,
                title: \.title,
                accessibilityLabel: "Media"
            )
            .fixedSize()
            V2SearchField(text: $library.searchText, placeholder: "Search prompts")
                .frame(minWidth: 140)
            Menu {
                sourceButton(.all)
                sourceButton(.favorites)
                sourceButton(.unsorted)
                sourceButton(.hidden)
                if !library.folders.isEmpty {
                    Divider()
                    ForEach(library.folders) { folder in sourceButton(.folder(folder.id)) }
                }
            } label: {
                if compactChips {
                    V2IconChipLabel(icon: "folder")
                } else {
                    V2ChipLabel(title: source == .all ? "All folders" : library.title(for: source), icon: "folder")
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(source == .all ? "All folders" : library.title(for: source))
            .accessibilityLabel("Folder")

            // Favorites on / off, as on the web (the folder menu lists it too).
            Button {
                library.open(source == .favorites ? .all : .favorites)
            } label: {
                Group {
                    if compactChips {
                        V2IconChipLabel(icon: source == .favorites ? "heart.fill" : "heart")
                    } else {
                        V2ChipLabel(title: "Favorites", icon: source == .favorites ? "heart.fill" : "heart", showsChevron: false)
                    }
                }
                .overlay(Capsule().strokeBorder(source == .favorites ? Color.appChosen : Color.clear, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Favorites")
            .accessibilityLabel("Favorites")
            .accessibilityAddTraits(source == .favorites ? [.isButton, .isSelected] : .isButton)
        }
        .padding(.horizontal, padding)
        .padding(.bottom, 14)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toolbarWidth = $0 }
    }

    private func sourceButton(_ filter: OnlineLibraryFilter) -> some View {
        Button {
            library.open(filter)
        } label: {
            if filter == source {
                Label(library.title(for: filter), systemImage: "checkmark")
            } else {
                Text(library.title(for: filter))
            }
        }
    }

    /// "1,284 generations · updated 2 min ago", as on the design.
    private func countText(now: Date) -> String {
        let total = library.totalCount
        let count = total ?? library.loadedGenerationCount
        let noun = library.media == .all ? (count == 1 ? "generation" : "generations")
            : library.media == .audio ? (count == 1 ? "audio clip" : "audio clips")
            : count == 1 ? String(library.media.title.lowercased().dropLast()) : library.media.title.lowercased()
        var parts = ["\(count.formatted())\(total == nil && library.canLoadMore ? "+" : "") \(noun)"]
        if !library.selection.isEmpty { parts.insert("\(library.selection.count) selected", at: 0) }
        if let loaded = library.lastLoaded {
            parts.append(now.timeIntervalSince(loaded) < 60 ? "updated just now" : "updated " + Self.relative.localizedString(for: loaded, relativeTo: now))
        }
        return parts.joined(separator: " · ")
    }

    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    private var grid: some View {
        GeometryReader { geometry in
            // Fitted like the browser's grid: whole columns, tiles stretched to fill
            // the row. A fixed count also lets ↑ and ↓ move by exactly one row.
            let gridWidth = max(geometry.size.width - padding * 2, baseCellWidth)
            let columnCount = max(1, Int((gridWidth + spacing) / (baseCellWidth + spacing)))
            let cellWidth = (gridWidth - CGFloat(columnCount - 1) * spacing) / CGFloat(columnCount)
            ScrollViewReader { proxy in
                ScrollView {
                    if let error = library.lastError {
                        SettingsResultBanner(message: error, tone: .error)
                            .padding(.horizontal, padding)
                    }
                    if library.hasLoaded, library.items.isEmpty, !library.isLoading {
                        emptyState
                    }
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(minimum: cellWidth, maximum: cellWidth), spacing: spacing), count: columnCount),
                        spacing: spacing
                    ) {
                        ForEach(library.items) { item in
                            OnlineLibraryTile(
                                item: item,
                                size: cellWidth,
                                showsName: !explorer.thumbnailsOnly,
                                isSelected: library.selection.contains(item.id),
                                isSaved: library.isSaved(item)
                            )
                            .id(item.id)
                            .onTapGesture { click(item) }
                            .contextMenu { OnlineLibraryItemMenu(item: item) }
                            .onAppear {
                                if item.id == library.items.last?.id { Task { await library.loadMore() } }
                            }
                        }
                    }
                    .padding(.horizontal, padding)
                    .padding(.top, 4)
                    .padding(.bottom, padding)

                    if library.isLoading {
                        ProgressView().controlSize(.small).padding(AppSpacing.xl)
                    }
                }
                .onChange(of: library.focusedID) { _, id in
                    guard let id else { return }
                    withAnimation(.easeInOut(duration: 0.12)) { proxy.scrollTo(id) }
                }
            }
            .onAppear { library.columnsPerRow = columnCount }
            .onChange(of: columnCount) { _, count in library.columnsPerRow = count }
        }
    }

    private var emptyState: some View {
        VStack(spacing: AppSpacing.md) {
            Image(systemName: source == .hidden ? "eye.slash" : "cloud")
                .font(.appIcon(32))
                .foregroundStyle(Color.appMuted.opacity(0.6))
            Text(emptyText)
                .font(.appCallout)
                .foregroundStyle(Color.appMuted)
                .multilineTextAlignment(.center)
        }
        .padding(AppSpacing.xxxl)
        .frame(maxWidth: .infinity)
    }

    private var emptyText: String {
        if !library.searchText.trimmingCharacters(in: .whitespaces).isEmpty { return "No prompts match “\(library.searchText)”." }
        if source == .hidden { return "Nothing is hidden." }
        switch library.media {
        case .all: return "No generations here yet."
        case .image: return "No images here yet."
        case .video: return "No videos here yet."
        case .audio: return "No audio here yet."
        }
    }

    /// Click selects one; ⌘- or ⇧-click adds or removes; a double-click opens the
    /// preview. The clicked item fills the Details column.
    private func click(_ item: OnlineLibraryStore.Item) {
        if NSApp.currentEvent?.clickCount == 2 {
            library.focus(item)
            library.previewOpen = true
            return
        }
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) || flags.contains(.shift) {
            if library.selection.contains(item.id) {
                library.selection.remove(item.id)
            } else {
                library.selection.insert(item.id)
            }
            library.focusedID = item.id
        } else {
            library.focus(item)
        }
    }

    /// v2 has no footer: this bar appears only for a selection, a running save
    /// or its result. The focused item's own actions are in the details panel.
    @ViewBuilder
    private var footer: some View {
        let selected = library.items.filter { library.selection.contains($0.id) }
        if library.progress != nil || library.outcome != nil || selected.count > 1 {
            let plib = library.plibAvailability(for: selected)
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                if let progress = library.progress {
                    OnlineLibraryProgressRow(progress: progress) { library.cancelDownloads() }
                } else if library.outcome != nil {
                    OnlineLibraryOutcomeBanner(library: library)
                }
                if selected.count > 1 {
                    HStack(spacing: 8) {
                        Text("\(selected.count) selected")
                            .font(.appSans(13, .semibold))
                            .foregroundStyle(Color.appPrimaryText)
                        Text("Saves to \(library.destination.lastPathComponent)")
                            .font(.appCaption)
                            .foregroundStyle(Color.appMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: AppSpacing.md)
                        Button("Save .plib") { library.downloadPlibForSelection() }
                            .buttonStyle(AppLabeledButtonStyle(height: 36))
                            .fixedSize()
                            .disabled(!plib.allowed || library.isDownloading)
                            .help(plib.reason ?? "One .plib per image generation, with its images and reference images")
                        Button("Save \(selected.count) to this Mac") { library.downloadSelection() }
                            .buttonStyle(AppPrimaryButtonStyle(verticalPadding: 9))
                            .fixedSize()
                            .disabled(library.isDownloading)
                    }
                }
            }
            .padding(.horizontal, padding)
            .padding(.vertical, 12)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.appBorder).frame(height: 1)
            }
        }
    }
}

/// Right-click menu for a tile. Acts on the selection when the tile is part of it.
private struct OnlineLibraryItemMenu: View {
    let item: OnlineLibraryStore.Item

    @Environment(ExplorerViewModel.self) private var explorer
    private var library: OnlineLibraryStore { .shared }

    private var targets: [OnlineLibraryStore.Item] {
        library.selection.contains(item.id) ? library.items.filter { library.selection.contains($0.id) } : [item]
    }

    var body: some View {
        Button("Preview") {
            library.focus(item)
            library.previewOpen = true
        }
        Divider()
        Button(targets.count > 1 ? "Save \(targets.count) Items to This Mac" : "Save to This Mac") { library.download(targets) }
            .disabled(library.isDownloading)
        let plib = library.plibAvailability(for: targets)
        Button(plib.allowed ? "Save as .plib" : "Save as .plib (\(plib.reason ?? "unavailable"))") { library.downloadPlib(targets) }
            .disabled(!plib.allowed || library.isDownloading)
        if let prompt = item.generation.visiblePrompt {
            Divider()
            Button(item.isAudio ? "Copy Text" : "Copy Prompt") {
                ClipboardService.copyString(prompt)
                explorer.showToast(item.isAudio ? "Text copied" : "Prompt copied", type: .success)
            }
        }
        if let saved = library.savedURL(for: item) {
            Divider()
            Button("Show in Explorer") {
                library.closePage()
                Task { await explorer.navigate(toDropped: saved) }
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
        }
    }
}

/// A v2 grid tile: square art on `card`, 14pt corners, a white ring when
/// selected. Video shows its length, drafts and blind presets are marked, and
/// audio draws a waveform with its title instead of a picture.
private struct OnlineLibraryTile: View {
    let item: OnlineLibraryStore.Item
    let size: CGFloat
    let showsName: Bool
    let isSelected: Bool
    let isSaved: Bool

    @State private var image: NSImage?
    @State private var didLoad = false

    private var generation: ArtOfficialGeneration { item.generation }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            ZStack {
                RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous)
                    .fill(Color.appSurface)
                if item.isAudio {
                    audioFace
                } else if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size, height: size)
                        .clipped()
                } else if didLoad {
                    Image(systemName: item.isVideo ? "film" : "photo")
                        .font(.system(size: size * 0.2))
                        .foregroundStyle(Color.appMuted)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous))
            .overlay(alignment: .topLeading) {
                if generation.isFavorite == true, !item.isAudio {
                    Circle().fill(Color.appDot).frame(width: 8, height: 8).padding(12)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    if generation.isBlind == true { V2ScrimBadge(text: "BLIND", icon: "lock.fill") }
                    if generation.videoDraft == true { V2ScrimBadge(text: "DRAFT") }
                    if isSaved { V2ScrimBadge(text: "SAVED", icon: "checkmark") }
                }
                .padding(8)
            }
            .overlay(alignment: .bottomLeading) {
                if item.isVideo {
                    V2ScrimBadge(text: generation.durationText ?? "VIDEO", icon: "play.fill").padding(8)
                }
            }
            .padding(2)
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.tile + 2, style: .continuous)
                    .strokeBorder(isSelected ? Color.appChosen : Color.clear, lineWidth: 2)
            )

            if showsName {
                Text(caption)
                    .font(.appCaption)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(isSelected ? Color.appPrimaryText : Color.appMuted)
                    .padding(.horizontal, 4)
                    .frame(width: size, alignment: .leading)
            }
        }
        .frame(width: size + 4)
        .contentShape(Rectangle())
        .task(id: item.id) {
            guard !item.isAudio else { didLoad = true; return }
            image = await OnlineLibraryStore.shared.thumbnail(for: item)
            didLoad = true
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var audioFace: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "play.fill")
                    .font(.appIcon(12))
                    .foregroundStyle(Color.appPrimaryText)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.appElevatedSurface))
                Spacer()
                if let duration = generation.durationText {
                    Text(duration).font(.appCaption.monospacedDigit()).foregroundStyle(Color.appMuted)
                }
            }
            Spacer(minLength: 0)
            V2WaveformBars(seed: item.path, count: max(10, Int(size / 7)), height: min(48, size * 0.28))
            Text(item.trackName.map { "\($0) · \(generation.title)" } ?? generation.title)
                .font(.appSans(11, .semibold))
                .foregroundStyle(Color.appPrimaryText)
                .lineLimit(2)
        }
        .padding(12)
        .frame(width: size, height: size, alignment: .topLeading)
    }

    private var caption: String {
        if item.isAudio { return generation.audioTaskName ?? "Audio" }
        return generation.modelName.map { "\($0) · \(generation.title)" } ?? generation.title
    }

    private var accessibilityText: String {
        var parts = [generation.title]
        if item.isVideo { parts.append("video" + (generation.durationText.map { ", \($0)" } ?? "")) }
        if item.isAudio { parts.append("audio") }
        if let model = generation.modelName { parts.append(model) }
        if generation.videoDraft == true { parts.append("draft") }
        if generation.isFavorite == true { parts.append("favorite") }
        if generation.isBlind == true { parts.append("blind preset") }
        if isSaved { parts.append("saved") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Details column

/// The focused item: a preview (image, video player or audio player), then its details.
private struct OnlineLibraryDetailColumn: View {
    @Bindable private var library = OnlineLibraryStore.shared
    @Environment(ExplorerViewModel.self) private var explorer

    var body: some View {
        Group {
            if let item = library.focusedItem {
                VStack(spacing: 0) {
                    if !explorer.previewPaneCollapsed {
                        OnlineLibraryPreview(item: item)
                            .id(item.id)
                            .padding([.horizontal, .top], 14)
                    }
                    OnlineLibraryInfoCards(item: item)
                        .id(item.id)
                }
            } else {
                VStack(spacing: AppSpacing.md) {
                    Image(systemName: "sidebar.right")
                        .font(.appIcon(32))
                        .foregroundStyle(Color.appMuted.opacity(0.6))
                    Text("Select an item to see its details")
                        .font(.appCallout)
                        .foregroundStyle(Color.appMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// Image: the thumbnail at once, then the full-size original. Video: a player
/// streaming the file. Audio: a waveform player.
private struct OnlineLibraryPreview: View {
    let item: OnlineLibraryStore.Item

    @State private var image: NSImage?
    @State private var mediaURL: URL?
    @State private var audio = V2AudioPlayback()

    var body: some View {
        Group {
            if item.isAudio {
                audioPlayer
            } else if item.isVideo {
                ZStack {
                    RoundedRectangle(cornerRadius: AppRadius.tile).fill(Color.black)
                    if let mediaURL {
                        VideoPlayer(player: AVPlayer(url: mediaURL))
                    } else if let image {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .aspectRatio(aspect, contentMode: .fit)
                .frame(maxHeight: 260)
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: AppRadius.tile).fill(Color.appSurface)
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(height: 280)
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { OnlineLibraryStore.shared.previewOpen = true }
            }
        }
        .task {
            if item.isAudio {
                if let url = await OnlineLibraryStore.shared.playbackURL(for: item) { audio.load(url) }
                return
            }
            image = await OnlineLibraryStore.shared.thumbnail(for: item)
            if item.isVideo {
                mediaURL = await OnlineLibraryStore.shared.playbackURL(for: item)
            } else if let full = await OnlineLibraryStore.shared.previewImage(for: item) {
                image = full
            }
        }
        .onDisappear { audio.stop() }
    }

    private var aspect: CGFloat {
        let parts = (item.generation.aspectRatio ?? "16:9").split(separator: ":").compactMap { Double($0) }
        guard parts.count == 2, parts[1] > 0 else { return 16.0 / 9.0 }
        return parts[0] / parts[1]
    }

    private var audioPlayer: some View {
        VStack(alignment: .leading, spacing: 14) {
            V2WaveformBars(seed: item.path, count: 40, height: 64, progress: audio.progress, barColor: .appDash)
            HStack(spacing: 10) {
                Button {
                    audio.toggle()
                } label: {
                    Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                        .font(.appIcon(13))
                        .foregroundStyle(Color.appChosenInk)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.appChosen))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(audio.isPlaying ? "Pause" : "Play")
                Text(V2AudioPlayback.clock(audio.current))
                    .font(.appSans(11, .semibold).monospacedDigit())
                    .foregroundStyle(Color.appPrimaryText)
                Text("/ " + (audio.duration > 0 ? V2AudioPlayback.clock(audio.duration) : (item.generation.durationText ?? "–")))
                    .font(.appSans(11, .semibold).monospacedDigit())
                    .foregroundStyle(Color.appMuted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: AppRadius.tile).fill(Color.appSurface))
    }
}

/// The details for one online item, shared by the page's Details column and the
/// online lightbox's sidebar (which shows its actions as buttons below instead).
struct OnlineLibraryInfoCards: View {
    let item: OnlineLibraryStore.Item
    var showsActions = true

    @Bindable private var library = OnlineLibraryStore.shared
    @Environment(ExplorerViewModel.self) private var explorer

    private var generation: ArtOfficialGeneration { item.generation }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    titleBlock
                    statGrid
                    if generation.draftOf != nil { draftRow }
                    if let note = ArtOfficialModels.retirementNote(for: generation.modelTier) {
                        Text(note).font(.appCaption).foregroundStyle(Color.appMuted)
                    }
                    promptCard
                    if let references = generation.referencePaths, !references.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            SettingsEyebrow("References")
                            OnlineLibraryReferenceStrip(paths: references)
                        }
                    }
                    libraryRows
                }
                .padding(14)
            }
            if showsActions {
                actions
                    .padding(14)
            }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.trackName.map { "\($0) · \(generation.title)" } ?? generation.title)
                .font(.appSans(14, .bold))
                .foregroundStyle(Color.appPrimaryText)
                .lineLimit(3)
                .textSelection(.enabled)
            HStack(spacing: 6) {
                if let provider = generation.modelProvider {
                    Circle()
                        .fill(provider == .google ? Color.providerGoogle : Color.providerByteDance)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                }
                Text([generation.modelName, generation.date?.formatted(date: .abbreviated, time: .omitted)].compactMap { $0 }.joined(separator: " · "))
                    .font(.appCallout)
                    .foregroundStyle(Color.appSecondaryText)
            }
        }
    }

    private struct Stat: Identifiable {
        let label: String
        let value: String
        var credit = false
        var id: String { label }
    }

    private var stats: [Stat] {
        var list: [Stat] = []
        switch generation.kind {
        case .video:
            if let length = generation.durationSeconds { list.append(Stat(label: "Length", value: "\(Int(length)) s")) }
            if let aspect = generation.aspectRatio { list.append(Stat(label: "Aspect", value: aspect)) }
            if let quality = generation.resolution { list.append(Stat(label: "Quality", value: quality)) }
            list.append(Stat(label: "Sound", value: generation.generateAudio == false ? "Off" : "On"))
            list.append(Stat(label: "Refs", value: refsText))
        case .audio:
            list.append(Stat(label: "Type", value: generation.audioTaskName ?? "Audio"))
            if let length = generation.durationText { list.append(Stat(label: "Length", value: length)) }
            let ext = (item.path as NSString).pathExtension.uppercased()
            if !ext.isEmpty { list.append(Stat(label: "Format", value: ext)) }
        case .image:
            if let aspect = generation.aspectRatio { list.append(Stat(label: "Aspect", value: aspect)) }
            if let quality = generation.resolution { list.append(Stat(label: "Quality", value: quality)) }
            let count = generation.numberOfImages ?? generation.outputPaths?.count ?? 1
            list.append(Stat(label: "Images", value: "\(count)"))
            list.append(Stat(label: "Refs", value: refsText))
        }
        if let cost = generation.actualCost, cost > 0 {
            list.append(Stat(label: "Cost", value: cost.formatted(.number.precision(.fractionLength(0...1))), credit: true))
        }
        return list
    }

    private var refsText: String {
        let count = generation.referencePaths?.count ?? 0
        return count == 0 ? "None" : "\(count)"
    }

    private var statGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(stats) { stat in
                V2StatTile(label: stat.label, value: stat.value, valueColor: stat.credit ? .appCredit : .appPrimaryText)
            }
        }
    }

    private var draftRow: some View {
        HStack(spacing: 8) {
            Text("Final of a draft")
                .font(.appCallout)
                .foregroundStyle(Color.appSecondaryText)
            Spacer(minLength: 0)
            if let draft = library.draftItem(for: item) {
                Button("Show draft") { library.focus(draft) }
                    .buttonStyle(.plain)
                    .font(.appSans(12, .semibold))
                    .foregroundStyle(Color.appPrimaryText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: AppRadius.tile).fill(Color.appSurface))
    }

    @ViewBuilder
    private var promptCard: some View {
        if let prompt = generation.visiblePrompt {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SettingsEyebrow(item.isAudio ? "Text" : "Prompt")
                    Spacer()
                    Button {
                        ClipboardService.copyString(prompt)
                        explorer.showToast(item.isAudio ? "Text copied" : "Prompt copied", type: .success)
                    } label: {
                        Image(systemName: "doc.on.doc").font(.appIcon(12, weight: .semibold))
                    }
                    .buttonStyle(AppIconButtonStyle(width: 30, height: 30, cornerRadius: 15))
                    .help("Copy")
                    .accessibilityLabel(item.isAudio ? "Copy text" : "Copy prompt")
                }
                Text(prompt)
                    .font(.appBody)
                    .lineSpacing(3)
                    .foregroundStyle(Color.appSecondaryText)
                    .textSelection(.enabled)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: AppRadius.tile).fill(Color.appSurface))
        } else if generation.isBlind == true {
            VStack(alignment: .leading, spacing: 6) {
                SettingsEyebrow("Prompt")
                Text("This preset keeps its prompt private. Its .plib loads the preset in Art Official without showing the words.")
                    .font(.appBody)
                    .lineSpacing(3)
                    .foregroundStyle(Color.appSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: AppRadius.tile).fill(Color.appSurface))
        }
    }

    private var libraryRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("Folder", folderName)
            if generation.isFavorite == true { row("Favorite", "Yes") }
            if generation.isHidden == true { row("Hidden on the web", "Yes") }
            if let saved = library.savedURL(for: item) {
                row("Saved", saved.deletingLastPathComponent().lastPathComponent + "/" + saved.lastPathComponent)
            } else if library.isSaved(item) {
                row("Saved", "Moved or renamed")
            }
            if library.isPlibSaved(item) { row(".plib", "Saved") }
        }
    }

    @ViewBuilder
    private var actions: some View {
        let saved = library.savedURL(for: item)
        let plib = library.plibAvailability(for: [item])
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if item.isImage {
                    Button(library.isPlibSaved(item) ? ".plib saved" : "Save .plib") { library.downloadPlib([item]) }
                        .buttonStyle(AppLabeledButtonStyle(height: 44))
                        .frame(maxWidth: .infinity)
                        .disabled(!plib.allowed || library.isPlibSaved(item) || library.isDownloading)
                        .help(plib.reason ?? "The generation's images and reference images in one .plib")
                }
                if let saved {
                    Button("Show in Explorer") {
                        library.closePage()
                        Task { await explorer.navigate(toDropped: saved) }
                    }
                    .buttonStyle(AppLabeledButtonStyle(height: 44))
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([saved])
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(AppIconButtonStyle(width: 44, height: 44, cornerRadius: 22))
                    .help("Show in Finder")
                    .accessibilityLabel("Show in Finder")
                }
            }
            if saved == nil {
                Button {
                    library.download([item])
                } label: {
                    Text("Save to a folder on this Mac").frame(maxWidth: .infinity)
                }
                .buttonStyle(AppPrimaryButtonStyle(verticalPadding: 13))
                .disabled(library.isDownloading)
            }
        }
    }

    private var folderName: String {
        guard let id = generation.folderID else { return "Unsorted" }
        return library.folders.first { $0.id == id }?.name ?? "Unsorted"
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.appCallout)
                .foregroundStyle(Color.appMuted)
            Spacer(minLength: AppSpacing.md)
            Text(value)
                .font(.appSans(12, .semibold))
                .foregroundStyle(Color.appPrimaryText)
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

/// Opens the sign-in window for callers without `openWindow` (the App's
/// commands post `.openArtOfficialSignIn`).
private struct ArtOfficialSignInHost: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: .openArtOfficialSignIn)) { _ in
            openWindow(id: ArtOfficialSignInWindow.windowID)
        }
    }
}

extension View {
    func artOfficialSignInHost() -> some View {
        modifier(ArtOfficialSignInHost())
    }
}

extension Notification.Name {
    /// Posted by Library ▸ Online Library when signed out; `artOfficialSignInHost()` opens the sign-in window.
    static let openArtOfficialSignIn = Notification.Name("openArtOfficialSignIn")
}

/// A generation's reference images as small thumbnails (from the online cache).
struct OnlineLibraryReferenceStrip: View {
    let paths: [String]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.md) {
                ForEach(paths, id: \.self) { path in
                    OnlineLibraryReferenceThumbnail(path: path)
                }
            }
        }
    }
}

private struct OnlineLibraryReferenceThumbnail: View {
    let path: String

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: AppRadius.sm).fill(Color.appSurface)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ProgressView().controlSize(.mini)
            }
        }
        .frame(width: 60, height: 60)
        .clipped()
        .cornerRadius(AppRadius.sm)
        .contextMenu {
            if let image {
                Button("Copy Reference Image") { ClipboardService.copyImage(image) }
            }
        }
        .task(id: path) { image = await OnlineLibraryStore.shared.referenceImage(path) }
        .accessibilityLabel("Reference image")
    }
}
