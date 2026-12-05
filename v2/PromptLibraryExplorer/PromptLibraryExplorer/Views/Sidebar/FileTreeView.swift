import SwiftUI
import UniformTypeIdentifiers

struct FileTreeView: View {
    @Environment(ExplorerViewModel.self) private var vm
    @AppStorage("sidebar.favorites.expanded") private var favoritesExpanded = true
    @AppStorage("sidebar.folders.expanded") private var foldersExpanded = true
    /// Settings ▸ Art Official ▸ Show the Online Library in the sidebar (on by default).
    @AppStorage(OnlineLibrarySidebarSection.visibleKey) private var showOnlineLibrary = true
    @State private var folderQuery = ""
    @State private var folderMatches: [FolderSearchService.Match] = []
    @State private var isSearchingFolders = false

    private var isFilteringFolders: Bool {
        !folderQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            SidebarToolbar()
            Rectangle()
                .fill(Color.appLine)
                .frame(height: 1)
                .padding(.horizontal, 14)
                .accessibilityHidden(true)
            treeBody
        }
    }

    private var treeBody: some View {
        ScrollViewReader { proxy in
            List {
                // Favorites
                SidebarSectionHeader(title: "Favorites", isExpanded: $favoritesExpanded, isFirstSection: true)
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
                if favoritesExpanded {
                    FavoriteItemView(name: "Desktop", icon: "desktopcomputer", favorite: .desktop)
                    FavoriteItemView(name: "Documents", icon: "doc.text", favorite: .documents)
                    FavoriteItemView(name: "Pictures", icon: "photo", favorite: .pictures)
                }

                // Art Official account and its online library (Views/OnlineLibrary)
                if showOnlineLibrary {
                    OnlineLibrarySidebarSection()
                }

                // Ingest Inbox (only with a watched folder configured)
                InboxSidebarSection()

                // Recent Folders
                RecentFoldersSidebarSection()

                // Smart Folders
                SmartFolderSidebarView(smartFolders: vm.smartFolders)

                // Collections
                CollectionsSidebarSection()

                // Tags
                TagFilterSidebarView()

                // Folder Tree
                if vm.explorerRootPath != nil {
                    // Headers are inline rows (not the Section `header:` slot) so
                    // macOS doesn't attach its native hover-reveal section-collapse
                    // chevron, and sections don't add their large inter-section gaps.
                    SidebarSectionHeader(
                        title: "Folders",
                        isExpanded: $foldersExpanded,
                        isCollapsed: vm.isSidebarTreeCollapsed,
                        expandedIcon: "rectangle.compress.vertical",
                        collapsedIcon: "rectangle.expand.vertical",
                        helpText: vm.isSidebarTreeCollapsed ? "Restore Folder Expansion" : "Collapse Top-Level Folders"
                    ) {
                        vm.toggleSidebarTreeCollapse()
                    }
                    .listRowSeparator(.hidden)
                    .selectionDisabled()

                    if foldersExpanded {
                        SidebarFilterField(
                            placeholder: "Filter Folders",
                            text: $folderQuery,
                            isBusy: isSearchingFolders
                        )

                        if isFilteringFolders {
                            ForEach(folderMatches) { match in
                                FolderSearchResultRow(match: match, query: folderQuery)
                            }
                            if !isSearchingFolders, folderMatches.isEmpty {
                                Text("No folders match \u{201C}\(folderQuery)\u{201D}")
                                    .font(.appSidebarDetail)
                                    .foregroundStyle(Color.appSidebarSecondaryText)
                                    .padding(.leading, AppSpacing.xl + AppSpacing.xs)
                                    .padding(.vertical, AppSpacing.xxs)
                                    .selectionDisabled()
                            }
                        } else {
                            ForEach(vm.sidebarFolders) { folder in
                                SidebarFolderRow(item: folder)
                                    .id(folder.id)
                            }
                        }
                    }
                }
            }
            .onAppear {
                scrollToSelection(using: proxy)
            }
            .onChange(of: vm.selectedFolderPath?.standardizedFileURL.path) { _, _ in
                scrollToSelection(using: proxy)
            }
            .onChange(of: vm.sidebarFolders) { _, _ in
                scrollToSelection(using: proxy)
            }
            .task(id: FolderSearchKey(query: folderQuery, root: vm.explorerRootPath?.path)) {
                await searchFolders()
            }
            .onChange(of: vm.explorerRootPath) { _, _ in
                folderQuery = ""
            }
            .onChange(of: vm.activePane) { _, activePane in
                guard activePane == .sidebar else { return }
                scrollToSelection(using: proxy)
            }
        }
        .listStyle(.sidebar)
        .environment(\.defaultMinListRowHeight, 24)
        .scrollContentBackground(.hidden)
        .background(Color.appBackground)
        // v2: the account card sits at the sidebar's bottom (Main artboard).
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showOnlineLibrary {
                SidebarAccountCard()
                    .padding(10)
            }
        }
    }

    /// Debounced walk of the whole root; the task is cancelled when the query changes.
    private func searchFolders() async {
        let query = folderQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let root = vm.explorerRootPath else {
            folderMatches = []
            isSearchingFolders = false
            return
        }
        isSearchingFolders = true
        try? await Task.sleep(nanoseconds: 200_000_000)
        guard !Task.isCancelled else { return }
        let matches = await FolderSearchService.findFolders(matching: query, under: root)
        guard !Task.isCancelled else { return }
        folderMatches = matches
        isSearchingFolders = false
    }

    private func scrollToSelection(using proxy: ScrollViewProxy) {
        guard let selectionPath = vm.selectedFolderPath?.standardizedFileURL.path else { return }
        guard vm.sidebarFolders.contains(where: { $0.id == selectionPath }) else { return }

        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.16)) {
                proxy.scrollTo(selectionPath, anchor: .center)
            }
        }
    }
}

struct SidebarSectionHeader: View {
    let title: String
    /// When provided, renders an always-visible leading disclosure chevron that
    /// collapses/expands the section. Static content (not a Button) so macOS
    /// doesn't auto-hide it until hover in a sidebar List header.
    var isExpanded: Binding<Bool>? = nil
    var isCollapsed: Bool? = nil
    var expandedIcon: String = "chevron.down"
    var collapsedIcon: String = "chevron.right"
    var helpText: String? = nil
    /// The topmost section draws no separator above itself.
    var isFirstSection = false
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            if let isExpanded {
                HStack(spacing: AppSpacing.md) {
                    Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.appIcon(10, weight: .bold))
                        .foregroundStyle(Color.appSidebarSecondaryText)
                        .frame(width: 12)

                    Text(title)
                        .font(.appSidebarHeader)
                        .tracking(2)
                        .textCase(.uppercase)
                        .foregroundStyle(Color.appSidebarHeaderText)
                }
                .contentShape(Rectangle())
                .onTapGesture { isExpanded.wrappedValue.toggle() }
                // Static content for layout reasons (see above), so expose it to
                // VoiceOver as a toggle button explicitly.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue(isExpanded.wrappedValue ? "Expanded" : "Collapsed")
                .accessibilityHint(isExpanded.wrappedValue ? "Collapses the \(title) section" : "Expands the \(title) section")
                .accessibilityAddTraits([.isButton, .isHeader])
                .accessibilityAction { isExpanded.wrappedValue.toggle() }
            } else {
                Text(title)
                    .font(.appSidebarHeader)
                        .tracking(2)
                        .textCase(.uppercase)
                    .foregroundStyle(Color.appSidebarHeaderText)
                    .accessibilityAddTraits(.isHeader)
            }

            Spacer(minLength: 0)

            if let action, let isCollapsed {
                // Rendered as static content (not a Button) so macOS doesn't
                // auto-hide it until hover the way it does for controls placed
                // in a sidebar List section header.
                Image(systemName: isCollapsed ? collapsedIcon : expandedIcon)
                    .font(.appIcon(11, weight: .semibold))
                    .foregroundStyle(Color.appSidebarSecondaryText)
                    .frame(width: 20, height: 20)
                    .background(
                        RoundedRectangle(cornerRadius: AppRadius.sm)
                            .fill(Color.appSurface.opacity(0.7))
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { action() }
                    .help(helpText ?? "")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(helpText ?? title)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { action() }
            }
        }
        .padding(.vertical, 5)
        // The whole row (not just the title) toggles the section; nested
        // controls keep their own taps because child gestures take priority.
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { isExpanded?.wrappedValue.toggle() }
        .textCase(nil)
        // Keeps the List's column as wide as the sidebar (Utilities/SidebarTableFitter).
        .background(SidebarTableWidthProbe().allowsHitTesting(false).accessibilityHidden(true))
        .sidebarSectionStart(isFirst: isFirstSection)
    }
}

// MARK: - Appearance toggle

/// Flips between dark and light. When following the system it switches to the
/// opposite of what's showing; right-click to choose System / Dark / Light.
// MARK: - Section separation

extension View {
    /// Marks the start of a top-level sidebar section: a hairline rule with
    /// breathing room above the section's header row.
    func sidebarSectionStart(isFirst: Bool = false) -> some View {
        modifier(SidebarSectionStart(isFirst: isFirst))
    }
}

private struct SidebarSectionStart: ViewModifier {
    let isFirst: Bool

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            if !isFirst {
                // The header label sits midway between this rule and the
                // next: the List already adds ~10 pt of row inset below a
                // header (its bottom inset + the next row's top), so the room
                // goes under the rule instead of over it.
                Rectangle()
                    .fill(Color.appBorder)
                    .frame(height: 1)
                    .padding(.top, 0)
                    .padding(.bottom, 10)
                    .accessibilityHidden(true)
            }
            content
        }
    }
}

// MARK: - Favorite Item

struct FavoriteItemView: View {
    @Environment(ExplorerViewModel.self) private var vm
    let name: String
    let icon: String
    let favorite: FavoriteFolder

    var body: some View {
        Button {
            vm.activePane = .sidebar
            Task { await vm.selectFavorite(favorite) }
        } label: {
            HStack(spacing: AppSpacing.md) {
                Image(systemName: icon)
                    .foregroundStyle(Color.appSidebarSecondaryText)
                    .frame(width: 18)

                Text(name)
                    .font(.appSidebarItem)
                    .foregroundStyle(Color.appSidebarText)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, AppSpacing.xxs)
    }
}

// MARK: - Sidebar Folder Row

struct SidebarFolderRow: View {
    @Environment(ExplorerViewModel.self) private var vm
    let item: SidebarFolderItem

    @State private var isDropTarget: Bool = false

    private var isSelected: Bool {
        vm.selectedFolderPath == item.url
    }

    var body: some View {
        folderRow
    }

    private var folderRow: some View {
        HStack(spacing: AppSpacing.md) {
            Group {
                if item.hasChildren {
                    // Rendered as static content (not a Button) so macOS doesn't
                    // auto-hide the disclosure arrow until hover the way it does
                    // for controls placed in sidebar List rows.
                    Image(systemName: item.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.appIcon(10, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.appPrimaryText.opacity(0.9) : Color.appSidebarSecondaryText)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            vm.activePane = .sidebar
                            vm.toggleSidebarFolderExpansion(for: item.url)
                        }
                        .help(item.isExpanded ? "Collapse" : "Expand")
                        .accessibilityLabel(item.isExpanded ? "Collapse \(item.name)" : "Expand \(item.name)")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction {
                            vm.activePane = .sidebar
                            vm.toggleSidebarFolderExpansion(for: item.url)
                        }
                } else {
                    Color.clear
                        .frame(width: 20, height: 20)
                }
            }

            Image(systemName: "folder.fill")
                .foregroundStyle(Color.appSidebarSecondaryText)
                .font(.appIcon(14))
                .accessibilityHidden(true)

            Text(item.name)
                .font(.appSidebarItem)
                .foregroundStyle(isSelected ? Color.appPrimaryText : Color.appSidebarText)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityLabel("\(item.name) folder")
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction {
                    vm.activePane = .sidebar
                    Task { await vm.selectFolder(item.url) }
                }

            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(item.depth) * 14)
        .padding(.vertical, AppSpacing.xs)
        .padding(.horizontal, AppSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        // v2: the chosen folder is a white pill with dark text.
        .v2SidebarChosen(isSelected, dropTarget: isDropTarget)
        .contentShape(Rectangle())
        .onTapGesture {
            vm.activePane = .sidebar
            Task { await vm.selectFolder(item.url) }
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTarget) { providers in
            Task {
                let urls = await URLDropLoader.loadURLs(from: providers)
                guard !urls.isEmpty else { return }

                let internalPaths = Set(vm.processedFolderContents.map(\.path))
                let isInternalDrag = urls.allSatisfy { internalPaths.contains($0.standardizedFileURL.path) }

                if isInternalDrag {
                    await vm.moveDraggedItems(urls, to: item.url)
                } else {
                    await vm.importExternalFiles(urls, to: item.url)
                }
            }
            return true
        }
    }
}

// MARK: - Folder Search

private struct FolderSearchKey: Equatable {
    let query: String
    let root: String?
}

/// A folder found by the sidebar filter: name plus where it lives under the root.
struct FolderSearchResultRow: View {
    @Environment(ExplorerViewModel.self) private var vm
    let match: FolderSearchService.Match
    let query: String

    private var isSelected: Bool {
        vm.selectedFolderPath?.standardizedFileURL.path == match.url.standardizedFileURL.path
    }

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: "folder.fill")
                .foregroundStyle(Color.appSidebarSecondaryText)
                .font(.appIcon(14))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                Text(sidebarHighlighted(match.name, query: query))
                    .font(.appSidebarItem)
                    .foregroundStyle(isSelected ? Color.appPrimaryText : Color.appSidebarText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !match.relativeParent.isEmpty {
                    Text(match.relativeParent)
                        .font(.appSidebarDetail)
                        .foregroundStyle(Color.appSidebarSecondaryText)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, AppSpacing.xxs)
        .padding(.horizontal, AppSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v2SidebarChosen(isSelected)
        .contentShape(Rectangle())
        .onTapGesture {
            vm.activePane = .sidebar
            Task { await vm.selectFolder(match.url) }
        }
        .help(match.relativeParent.isEmpty ? match.name : "\(match.relativeParent)/\(match.name)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(match.name) folder")
        .accessibilityValue(match.relativeParent.isEmpty ? "" : "in \(match.relativeParent)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { Task { await vm.selectFolder(match.url) } }
    }
}

// MARK: - Recent Folders

struct RecentFoldersSidebarSection: View {
    @Environment(ExplorerViewModel.self) private var vm
    @AppStorage("sidebar.recent.expanded") private var isExpanded = false

    var body: some View {
        if !vm.recentFolders.isEmpty {
            Group {
                SidebarSectionHeader(title: "Recent", isExpanded: $isExpanded)
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
                if isExpanded {
                ForEach(vm.recentFolders) { item in
                    RecentFolderRow(
                        item: item,
                        onOpen: {
                            vm.activePane = .sidebar
                            Task { await vm.openRecentFolder(item) }
                        },
                        onRemove: { vm.removeRecentFolder(item) }
                    )
                    .padding(.vertical, AppSpacing.xxs)
                }

                ClearRecentsRow { vm.clearRecentFolders() }
                    .padding(.vertical, AppSpacing.xxs)
                }
            }
        }
    }
}

/// "Clear Recents" that confirms in place: the first click swaps the row for
/// Cancel / Clear, so a stray click can't wipe the list. Reverts on its own
/// after a few seconds, or when the row goes away (section collapsed).
private struct ClearRecentsRow: View {
    let onClear: () -> Void

    @State private var isConfirming = false
    @State private var revertTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: "xmark.circle")
                .foregroundStyle(isConfirming ? Color.appError : Color.appSidebarSecondaryText)
                .frame(width: 18)

            if isConfirming {
                Text("Clear all?")
                    .font(.appSidebarItem)
                    .foregroundStyle(Color.appSidebarSecondaryText)

                Spacer(minLength: 0)

                Button("Cancel") { setConfirming(false) }
                    .buttonStyle(.plain)
                    .font(.appSidebarItem)
                    .foregroundStyle(Color.appSidebarSecondaryText)

                Button("Clear") {
                    setConfirming(false)
                    onClear()
                }
                .buttonStyle(.plain)
                .font(.appSidebarItemEmphasis)
                .foregroundStyle(Color.appError)
            } else {
                Button {
                    setConfirming(true)
                } label: {
                    HStack(spacing: AppSpacing.md) {
                        Text("Clear Recents")
                            .font(.appSidebarItem)
                            .foregroundStyle(Color.appSidebarSecondaryText)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { setConfirming(false) }
        .accessibilityElement(children: .contain)
    }

    private func setConfirming(_ confirming: Bool) {
        revertTask?.cancel()
        revertTask = nil
        isConfirming = confirming
        guard confirming else { return }
        revertTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            isConfirming = false
        }
    }
}

/// A recent-folder row: click to open, hover for the remove affordance.
/// The remove button is a sibling rather than nested inside the row button,
/// since nested buttons swallow each other's clicks on macOS.
private struct RecentFolderRow: View {
    let item: RecentItem
    let onOpen: () -> Void
    let onRemove: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: AppSpacing.xs) {
            Button(action: onOpen) {
                HStack(spacing: AppSpacing.md) {
                    Image(systemName: "clock")
                        .foregroundStyle(Color.appSidebarSecondaryText)
                        .frame(width: 18)

                    Text(item.name)
                        .font(.appSidebarItem)
                        .foregroundStyle(Color.appSidebarText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(item.path)

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.appIcon(10, weight: .bold))
                    .foregroundStyle(Color.appSidebarSecondaryText)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isHovering ? 1 : 0)
            .help("Remove from Recents")
            .accessibilityLabel("Remove \(item.name) from Recents")
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Remove from Recents") {
                onRemove()
            }
        }
    }
}


/// The sidebar's top row: Open Folder, then Undo / Redo for folder actions
/// (move, rename, delete…). These used to sit in the title bar.
private struct SidebarToolbar: View {
    @Environment(ExplorerViewModel.self) private var vm

    var body: some View {
        HStack(spacing: 6) {
            Button {
                Task { await vm.openFolder() }
            } label: {
                Label("Open Folder", systemImage: "folder.badge.plus")
                    .font(.appSans(12, .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(Color.appPrimaryText)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Capsule().strokeBorder(Color.appLine, lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Open Folder (⌘O)")

            Spacer(minLength: 0)

            SidebarRoundButton(symbol: "arrow.uturn.backward", label: "Undo", help: vm.undoMenuTitle, enabled: vm.canUndoFolderAction) {
                Task { await vm.undoLastFolderAction() }
            }
            SidebarRoundButton(symbol: "arrow.uturn.forward", label: "Redo", help: vm.redoMenuTitle, enabled: vm.canRedoFolderAction) {
                Task { await vm.redoLastFolderAction() }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }
}

/// A 30 pt round icon button (sidebar toolbar, browser bar).
struct SidebarRoundButton: View {
    let symbol: String
    let label: String
    let help: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.appIcon(12, weight: .semibold))
                .foregroundStyle(Color.appSecondaryText)
                .frame(width: 30, height: 30)
                .background(Circle().strokeBorder(Color.appLine, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(help)
        .accessibilityLabel(label)
    }
}
