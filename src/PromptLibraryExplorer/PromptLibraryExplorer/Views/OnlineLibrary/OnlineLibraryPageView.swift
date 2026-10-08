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
        HStack(spacing: 0) {
            OnlineLibraryGridColumn(source: source)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if detailWidth > 0 {
                Rectangle()
                    .fill(Color.appBorder)
                    .frame(width: 1)
                OnlineLibraryDetailColumn()
                    .frame(width: detailWidth)
            }
        }
        .background(Color.appBackground)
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

    private let spacing: CGFloat = AppSpacing.xs
    private let padding: CGFloat = AppSpacing.md

    /// The browser's base tile size (its thumbnail slider): 112…400 pt. Like the
    /// browser, the slider sets how many columns fit; the tiles then stretch so
    /// each row fills the width.
    private var baseCellWidth: CGFloat { 80 + CGFloat(explorer.thumbnailSize) * 32 + 8 }

    var body: some View {
        VStack(spacing: 0) {
            header
            grid
            footer
        }
        .background(Color.appBackground)
    }

    private var header: some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: "cloud")
                .font(.appCallout)
                .foregroundStyle(Color.appAccent)
                .accessibilityHidden(true)
            Text(library.title(for: source))
                .font(.appIcon(16, weight: .semibold))
                .foregroundStyle(Color.appPrimaryText)
                .lineLimit(1)
            Text(countText)
                .font(.appCaption.monospacedDigit())
                .foregroundStyle(Color.appMuted)
                .lineLimit(1)

            Spacer(minLength: AppSpacing.md)

            if !library.selection.isEmpty {
                Button("Deselect") { library.selection = [] }
                    .buttonStyle(AppLabeledButtonStyle(height: 24))
                    .help("Deselect All (⌥⌘A, or Esc)")
            }
            Button("Select All") { library.selectAll() }
                .buttonStyle(AppLabeledButtonStyle(height: 24))
                .disabled(library.items.isEmpty)

            Button {
                Task { await library.reload() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.appCallout)
            }
            .buttonStyle(AppIconButtonStyle(width: 24, height: 24, cornerRadius: AppRadius.sm, showsRestingChrome: false))
            .help("Reload")
            .accessibilityLabel("Reload")
            .disabled(library.isLoading)

            // Esc is owned by the key monitor (no key equivalent here).
            Button {
                library.closePage()
            } label: {
                Text("Done")
                    .font(.appCalloutEmphasis)
            }
            .buttonStyle(AppPrimaryButtonStyle(verticalPadding: AppSpacing.xs))
            .help("Back to the browser (Esc)")
        }
        .padding(.horizontal, AppSpacing.xl)
        .frame(height: LayoutMetrics.panelHeaderHeight)
        .overlay(alignment: .bottom) {
            Divider().background(Color.appBorder)
        }
    }

    private var countText: String {
        let count = library.items.count
        let base = "\(count)\(library.canLoadMore ? "+" : "") \(count == 1 ? "item" : "items")"
        return library.selection.isEmpty ? base : "\(library.selection.count) of \(base) selected"
    }

    private var grid: some View {
        GeometryReader { geometry in
            // Fitted like the browser's grid: whole columns, tiles stretched to fill
            // the row. A fixed count also lets ↑ and ↓ move by exactly one row.
            let gridWidth = max(geometry.size.width - padding * 2, baseCellWidth)
            let columnCount = max(1, Int((gridWidth + spacing) / (baseCellWidth + spacing)))
            let cellWidth = (gridWidth - CGFloat(columnCount - 1) * spacing) / CGFloat(columnCount)
            let itemSize = max(80, cellWidth - 8)
            ScrollViewReader { proxy in
                ScrollView {
                    if let error = library.lastError {
                        SettingsResultBanner(message: error, tone: .error)
                            .padding(AppSpacing.xl)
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
                                size: itemSize,
                                cellWidth: cellWidth,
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
                    .padding(padding)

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
                .foregroundStyle(Color.appMuted.opacity(0.5))
            Text(source == .hidden ? "Nothing is hidden." : "No generations here yet.")
                .font(.appCaption)
                .foregroundStyle(Color.appMuted)
        }
        .padding(AppSpacing.xxxl)
        .frame(maxWidth: .infinity)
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

    private var footer: some View {
        @Bindable var explorer = explorer
        let selected = library.items.filter { library.selection.contains($0.id) }
        let plib = library.plibAvailability(for: selected)
        return VStack(alignment: .leading, spacing: AppSpacing.sm) {
            if let progress = library.progress {
                OnlineLibraryProgressRow(progress: progress) { library.cancelDownloads() }
            } else if library.outcome != nil {
                OnlineLibraryOutcomeBanner(library: library)
            }

            HStack(spacing: AppSpacing.md) {
                // Thumbnail size, shared with the browser's slider.
                HStack(spacing: AppSpacing.xs) {
                    Image(systemName: "square.grid.3x3")
                        .font(.caption)
                        .foregroundStyle(Color.appMuted)
                    Slider(value: $explorer.thumbnailSize, in: 1...10, step: 1)
                        .frame(width: 80)
                        .onChange(of: explorer.thumbnailSize) { _, _ in
                            explorer.persistThumbnailSize()
                        }
                        .accessibilityLabel("Thumbnail Size")
                }

                Text(library.destination.path(percentEncoded: false))
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: AppSpacing.md)

                Button("Back Up All New") { library.backUpAllNew() }
                    .buttonStyle(AppLabeledButtonStyle(height: 24))
                    .disabled(library.isDownloading)

                Button("Download .plib") { library.downloadPlibForSelection() }
                    .buttonStyle(AppLabeledButtonStyle(height: 24))
                    .disabled(selected.isEmpty || !plib.allowed || library.isDownloading)
                    .help(selected.isEmpty ? "Select generations to save as .plib" : (plib.reason ?? "One .plib per generation, with its images and reference images"))

                Button(library.selection.isEmpty ? "Download" : "Download \(library.selection.count)") {
                    library.downloadSelection()
                }
                .buttonStyle(AppPrimaryButtonStyle(verticalPadding: AppSpacing.xs))
                .disabled(library.selection.isEmpty || library.isDownloading)
            }
        }
        .padding(.horizontal, AppSpacing.xl)
        .padding(.vertical, AppSpacing.md)
        .background(Color.appSurface)
        .overlay(alignment: .top) {
            Divider().background(Color.appBorder)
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
        Button(targets.count > 1 ? "Download \(targets.count) Items" : "Download") { library.download(targets) }
            .disabled(library.isDownloading)
        let plib = library.plibAvailability(for: targets)
        Button(plib.allowed ? "Download as .plib" : "Download as .plib (\(plib.reason ?? "unavailable"))") { library.downloadPlib(targets) }
            .disabled(!plib.allowed || library.isDownloading)
        if let prompt = item.generation.visiblePrompt {
            Divider()
            Button("Copy Prompt") {
                ClipboardService.copyString(prompt)
                explorer.showToast("Prompt copied", type: .success)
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

/// A grid tile in the browser's style: square thumbnail on the surface colour,
/// accent ring and tinted cell when selected, the file name below. No hover tooltip.
private struct OnlineLibraryTile: View {
    let item: OnlineLibraryStore.Item
    let size: CGFloat
    let cellWidth: CGFloat
    let showsName: Bool
    let isSelected: Bool
    let isSaved: Bool

    @State private var image: NSImage?
    @State private var didLoad = false

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            ZStack {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size, height: size)
                        .clipped()
                        .cornerRadius(AppRadius.sm)
                } else if didLoad {
                    Image(systemName: item.isVideo ? "film" : "photo")
                        .font(.system(size: size * 0.25))
                        .foregroundStyle(Color.appMuted)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: size, height: size)
            .background(Color.appSurface)
            .cornerRadius(AppRadius.md)
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.md)
                    .strokeBorder(isSelected ? Color.appAccent : Color.clear, lineWidth: 2)
            )
            .overlay(alignment: .topLeading) {
                HStack(spacing: AppSpacing.xxs) {
                    if item.generation.isFavorite == true { badge("heart.fill") }
                    if item.generation.isBlind == true { badge("lock.fill") }
                }
                .padding(AppSpacing.xs)
            }
            .overlay(alignment: .topTrailing) {
                if isSaved { badge("checkmark").padding(AppSpacing.xs) }
            }
            .overlay(alignment: .bottomTrailing) {
                if item.isVideo { badge("play.fill").padding(AppSpacing.xs) }
            }

            if showsName {
                Text(item.fileName)
                    .font(.appCaption)
                    .lineLimit(2)
                    .lineSpacing(2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(isSelected ? Color.appPrimaryText : Color.appMuted)
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.bottom, AppSpacing.xs)
                    .frame(width: cellWidth, alignment: .top)
                    .frame(minHeight: 38, alignment: .top)
            }
        }
        .frame(width: cellWidth)
        .contentShape(Rectangle())
        .background(
            RoundedRectangle(cornerRadius: AppRadius.md)
                .fill(isSelected ? Color.appSelected : Color.clear)
        )
        .task(id: item.id) {
            image = await OnlineLibraryStore.shared.thumbnail(for: item)
            didLoad = true
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var accessibilityText: String {
        var parts = [item.fileName]
        if item.isVideo { parts.append("video") }
        if item.generation.isFavorite == true { parts.append("favorite") }
        if item.generation.isBlind == true { parts.append("blind prompt") }
        if isSaved { parts.append("saved") }
        return parts.joined(separator: ", ")
    }

    private func badge(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.appMicro)
            .foregroundStyle(Color.white)
            .frame(width: 18, height: 18)
            .background(Circle().fill(Color.black.opacity(0.6)))
            .accessibilityHidden(true)
    }
}

// MARK: - Details column

/// Mirrors the browser's details panel: a Details header, a preview, then cards.
private struct OnlineLibraryDetailColumn: View {
    @Bindable private var library = OnlineLibraryStore.shared
    @Environment(ExplorerViewModel.self) private var explorer

    var body: some View {
        Group {
            if let item = library.focusedItem {
                VStack(spacing: 0) {
                    header
                    if !explorer.previewPaneCollapsed {
                        OnlineLibraryPreview(item: item)
                            .id(item.id)
                            .frame(height: 280)
                        Divider().background(Color.appBorder)
                    }
                    OnlineLibraryInfoCards(item: item)
                        .id(item.id)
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
        .background(Color.appSidebarBackground)
    }

    private var header: some View {
        HStack {
            Text("Details")
                .font(.appIcon(16, weight: .semibold))
                .foregroundStyle(Color.appPrimaryText)
            Spacer()
            Button {
                explorer.togglePreviewPane()
            } label: {
                Image(systemName: explorer.previewPaneCollapsed ? "eye.slash" : "eye")
                    .font(.appCallout)
            }
            .buttonStyle(AppIconButtonStyle(width: 24, height: 24, cornerRadius: AppRadius.sm, showsRestingChrome: false))
            .help(explorer.previewPaneCollapsed ? "Show Preview" : "Hide Preview")
            .accessibilityLabel(explorer.previewPaneCollapsed ? "Show Preview" : "Hide Preview")
        }
        .padding(.horizontal, AppSpacing.xl)
        .frame(height: LayoutMetrics.panelHeaderHeight)
        .background(Color.appBackground)
        .overlay(alignment: .bottom) {
            Divider().background(Color.appBorder)
        }
    }
}

/// The thumbnail at once, then the full-size original from the online cache.
private struct OnlineLibraryPreview: View {
    let item: OnlineLibraryStore.Item

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: AppRadius.lg)
                .fill(Color.appSurface.opacity(0.55))
                .overlay(
                    RoundedRectangle(cornerRadius: AppRadius.lg)
                        .strokeBorder(Color.appBorder, lineWidth: 1)
                )
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: AppRadius.lg))
                    .padding(AppSpacing.lg)
                    .overlay {
                        if item.isVideo {
                            Image(systemName: "play.circle.fill")
                                .font(.appIcon(36))
                                .foregroundStyle(Color.white.opacity(0.85))
                        }
                    }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, AppSpacing.xl)
        .padding(.vertical, AppSpacing.lg)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { OnlineLibraryStore.shared.previewOpen = true }
        .task {
            image = await OnlineLibraryStore.shared.thumbnail(for: item)
            if let full = await OnlineLibraryStore.shared.previewImage(for: item) { image = full }
        }
    }
}

/// The cards for one online item, shared by the page's Details column and the
/// online lightbox's sidebar (which shows its actions as buttons below instead).
struct OnlineLibraryInfoCards: View {
    let item: OnlineLibraryStore.Item
    var showsActions = true

    @Bindable private var library = OnlineLibraryStore.shared
    @Environment(ExplorerViewModel.self) private var explorer

    private var generation: ArtOfficialGeneration { item.generation }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                DetailCard(title: "File Name", collapsible: false) {
                    Text(item.fileName)
                        .font(.appBody)
                        .foregroundStyle(Color.appPrimaryText)
                        .textSelection(.enabled)
                    if let name = generation.name, !name.isEmpty {
                        Text(name)
                            .font(.appCallout)
                            .foregroundStyle(Color.appMuted)
                            .textSelection(.enabled)
                    }
                }

                promptCard

                DetailCard(title: "Generation Info") {
                    Grid(horizontalSpacing: AppSpacing.md, verticalSpacing: AppSpacing.md) {
                        GridRow {
                            cell("Model", generation.modelTier.map(Self.capitalized) ?? "—")
                            cell("Aspect Ratio", generation.aspectRatio ?? "—")
                        }
                        GridRow {
                            cell("Resolution", generation.resolution ?? "—")
                            cell("References", "\(generation.referencePaths?.count ?? 0)")
                        }
                        if let date = generation.date {
                            GridRow {
                                cell("Created", date.formatted(date: .abbreviated, time: .standard))
                                    .gridCellColumns(2)
                            }
                        }
                    }
                }

                if let references = generation.referencePaths, !references.isEmpty {
                    DetailCard(title: "Reference Images") {
                        OnlineLibraryReferenceStrip(paths: references)
                    }
                }

                DetailCard(title: "Online Library") {
                    row("Folder", folderName)
                    row("Favorite", generation.isFavorite == true ? "Yes" : "No")
                    row("Hidden", generation.isHidden == true ? "Yes" : "No")
                    Divider().background(Color.appBorder)
                    savedRows
                }
            }
            .padding(.horizontal, AppSpacing.xl)
            .padding(.vertical, AppSpacing.lg)
        }
    }

    @ViewBuilder
    private var promptCard: some View {
        if let prompt = generation.visiblePrompt {
            let expanded = DetailSectionState.shared.binding(for: "Prompt")
            DetailCard(title: nil) {
                HStack(alignment: .top, spacing: AppSpacing.sm) {
                    DetailSectionToggle(title: "Prompt", isExpanded: expanded) {
                        HStack(spacing: AppSpacing.sm) {
                            DetailSectionChevron(isExpanded: expanded.wrappedValue)
                                .foregroundStyle(Color.appMuted)
                            Image(systemName: "text.quote")
                                .font(.appCallout)
                                .foregroundStyle(Color.appAccent)
                            Text("Prompt")
                                .font(.appHeadline)
                                .foregroundStyle(Color.appPrimaryText)
                        }
                    }
                    Spacer()
                    Button {
                        ClipboardService.copyString(prompt)
                        explorer.showToast("Prompt copied", type: .success)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.appCaption)
                    }
                    .buttonStyle(AppIconButtonStyle(width: 22, height: 22, cornerRadius: AppRadius.sm, showsRestingChrome: false))
                    .help("Copy Prompt")
                    .accessibilityLabel("Copy Prompt")
                }
                if expanded.wrappedValue {
                    Text(prompt)
                        .font(.appBody)
                        .foregroundStyle(Color.appPrimaryText.opacity(0.9))
                        .textSelection(.enabled)
                        .padding(.top, AppSpacing.xs)
                }
            }
        } else if generation.isBlind == true {
            DetailCard(title: "Prompt") {
                Label("Blind preset: the prompt stays hidden, as it does on the web.", systemImage: "lock.fill")
                    .font(.appCallout)
                    .foregroundStyle(Color.appMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var savedRows: some View {
        let saved = library.savedURL(for: item)
        if let saved {
            row("Saved", saved.deletingLastPathComponent().lastPathComponent + "/" + saved.lastPathComponent)
        } else {
            row("Saved", library.isSaved(item) ? "Moved or renamed" : "Not yet")
        }
        if library.isPlibSaved(item) {
            row(".plib", "Saved")
        }
        if showsActions {
            actions(saved: saved)
        }
    }

    @ViewBuilder
    private func actions(saved: URL?) -> some View {
        if let saved {
            HStack(spacing: AppSpacing.sm) {
                Button("Show in Explorer") {
                    library.closePage()
                    Task { await explorer.navigate(toDropped: saved) }
                }
                .buttonStyle(AppLabeledButtonStyle(height: 24))
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([saved])
                }
                .buttonStyle(AppLabeledButtonStyle(height: 24))
            }
        }
        let plib = library.plibAvailability(for: [item])
        HStack(spacing: AppSpacing.sm) {
            if !library.isSaved(item) {
                Button("Download") { library.download([item]) }
                    .buttonStyle(AppPrimaryButtonStyle(verticalPadding: AppSpacing.xs))
                    .disabled(library.isDownloading)
            }
            if !item.isVideo {
                Button(library.isPlibSaved(item) ? ".plib Saved" : "Download .plib") { library.downloadPlib([item]) }
                    .buttonStyle(AppLabeledButtonStyle(height: 24))
                    .disabled(!plib.allowed || library.isPlibSaved(item) || library.isDownloading)
                    .help(plib.reason ?? "The generation's images and reference images in one .plib")
            }
        }
    }

    private var folderName: String {
        guard let id = generation.folderID else { return "Unsorted" }
        return library.folders.first { $0.id == id }?.name ?? "Unsorted"
    }

    private static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// The Generation Info cell style from the browser's details panel.
    private func cell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xxs) {
            Text(title)
                .font(.appFootnote)
                .foregroundStyle(Color.appMuted)
            Text(value)
                .font(.appIcon(13, weight: .medium))
                .foregroundStyle(Color.appPrimaryText)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.appSurface)
        .cornerRadius(AppRadius.md)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.appCalloutEmphasis)
                .foregroundStyle(Color.appMuted)
            Spacer(minLength: AppSpacing.md)
            Text(value)
                .font(.appCallout)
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
