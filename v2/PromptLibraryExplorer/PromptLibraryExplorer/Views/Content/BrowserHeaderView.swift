import SwiftUI
import UniformTypeIdentifiers

/// The browser's section bar, on the ground like the website's workspace
/// header. It holds what used to be in the window's title bar:
/// - back / forward, the listing's title (click it for the enclosing folders;
///   drop a file or folder on it to go there), a chip for a collection, smart
///   folder or listing with its close button, and search;
/// - the All / Images / Videos / Audio switch, Filters and Sort.
/// Everything here is also in the menu bar (Go, Edit ▸ Find / Search Mode,
/// View ▸ Filter / Sort By / Group By).
struct BrowserHeaderView: View {
    @Environment(ExplorerViewModel.self) private var vm

    @State private var rowWidth: CGFloat = 0
    @State private var leadingWidth: CGFloat = 0
    @State private var searchExpanded = false
    @State private var isDropTarget = false

    /// The search pill's width when there's room for it.
    private let searchWidth: CGFloat = 230

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                leadingCluster
                Spacer(minLength: 12)
                LibraryIndexingIndicator(isIndexing: vm.isLibraryIndexing, progress: vm.libraryIndexProgress)
                searchControl
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
            // The leading cluster's natural width, from a hidden copy, decides
            // whether search fits as a pill or folds to a button.
            .background(alignment: .leading) {
                leadingCluster.fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { leadingWidth = $0 }
                    .hidden()
                    .accessibilityHidden(true)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    mediaSwitch
                    filtersChip
                    sortChip
                    Spacer(minLength: 0)
                    folderTools
                }
                VStack(alignment: .leading, spacing: 8) {
                    mediaSwitch
                    HStack(spacing: 8) {
                        filtersChip
                        sortChip
                        Spacer(minLength: 0)
                        folderTools
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
        .background(Color.appGround)
        .onReceive(NotificationCenter.default.publisher(for: .focusSearchField)) { _ in
            // ⌘F while search is folded: open the pill, then focus it once
            // the field exists (it registers for this notification on creation).
            guard searchFolded else { return }
            searchExpanded = true
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .focusSearchField, object: nil)
            }
        }
    }

    // MARK: Leading: back / forward, title, context chip

    private var leadingCluster: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                roundButton("chevron.backward", label: "Back", help: "\(vm.backNavigationTitle) (⌘[)", enabled: vm.canNavigateBack) {
                    Task { await vm.navigateBack() }
                }
                roundButton("chevron.forward", label: "Forward", help: "\(vm.forwardNavigationTitle) (⌘])", enabled: vm.canNavigateForward) {
                    Task { await vm.navigateForward() }
                }
            }
            titleView
            contextChip
        }
    }

    private func roundButton(_ symbol: String, label: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.appIcon(12, weight: .bold))
                .foregroundStyle(Color.appPrimaryText)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.appPill))
                .overlay(Circle().strokeBorder(Color.appLine, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(help)
        .accessibilityLabel(label)
    }

    private var title: String {
        if let listing = vm.activeVirtualListing { return listing.title }
        if let collection = vm.activeCollection { return collection.name }
        if let smart = vm.activeSmartFolder { return smart.name }
        return vm.selectedFolderPath?.lastPathComponent ?? "Library"
    }

    /// Folders above the current one, nearest first (a plain folder listing only).
    private var enclosingFolders: [(name: String, url: URL)] {
        guard vm.activeVirtualListing == nil, vm.activeCollection == nil, vm.activeSmartFolder == nil else { return [] }
        return Array(vm.breadcrumbs.dropLast().reversed())
    }

    @ViewBuilder
    private var titleView: some View {
        let folders = enclosingFolders
        Group {
            if folders.isEmpty {
                V2DisplayTitle(text: title)
            } else {
                Menu {
                    ForEach(Array(folders.enumerated()), id: \.offset) { _, folder in
                        Button(folder.name) {
                            Task { await vm.selectFolder(folder.url) }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        V2DisplayTitle(text: title)
                        Image(systemName: "chevron.down")
                            .font(.appIcon(10, weight: .bold))
                            .foregroundStyle(Color.appMuted)
                    }
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help("Enclosing folders (⌘↑ goes up one)")
                .accessibilityLabel("\(title), enclosing folders")
            }
        }
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isDropTarget ? Color.appChosen.opacity(0.12) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isDropTarget ? Color.appChosen : Color.clear, lineWidth: 1)
        )
        // Quick navigation: drop a folder to open it, or a file to open its
        // folder with the file selected. Nothing is moved or copied.
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTarget) { providers in
            Task {
                let urls = await URLDropLoader.loadURLs(from: providers)
                guard let url = urls.first else { return }
                await vm.navigate(toDropped: url)
            }
            return true
        }
    }

    /// Collection, smart folder or listing: what it is, how many, and close.
    @ViewBuilder
    private var contextChip: some View {
        if let listing = vm.activeVirtualListing {
            closableChip(icon: listing.systemImage, text: "\(vm.virtualListingContents.count.formatted())", closeLabel: "Close \(listing.title)") {
                vm.closeVirtualListing()
            }
        } else if let collection = vm.activeCollection {
            closableChip(icon: "rectangle.stack", text: "Collection · \(collection.paths.count.formatted())", closeLabel: "Close Collection") {
                vm.openCollection(nil)
            }
        } else if vm.activeSmartFolder != nil {
            closableChip(icon: "gearshape.2", text: "Smart Folder", closeLabel: "Close Smart Folder") {
                vm.activeSmartFolder = nil
            }
        }
    }

    private func closableChip(icon: String, text: String, closeLabel: String, close: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.appIcon(11, weight: .semibold))
                .accessibilityHidden(true)
            Text(text)
                .font(.appSans(12, .semibold))
                .lineLimit(1)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.appIcon(9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(closeLabel)
            .accessibilityLabel(closeLabel)
        }
        .foregroundStyle(Color.appPrimaryText)
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: 30)
        .background(Capsule().fill(Color.appRaise2))
        .fixedSize()
    }

    // MARK: Search

    /// Search folds to a round button when the title needs the room, unless
    /// it's open or holds a query.
    private var searchFolded: Bool {
        guard rowWidth > 0 else { return false }
        return leadingWidth + 12 + searchWidth > rowWidth && !searchExpanded && vm.searchQuery.isEmpty
    }

    @ViewBuilder
    private var searchControl: some View {
        if searchFolded {
            Button {
                searchExpanded = true
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .focusSearchField, object: nil)
                }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.appIcon(14, weight: .semibold))
                    .foregroundStyle(Color.appSecondaryText)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.appPill))
                    .overlay(Circle().strokeBorder(Color.appLine, lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Search this folder (⌘F)")
            .accessibilityLabel("Search")
        } else {
            searchPill
        }
    }

    private var searchPlaceholder: String {
        switch vm.searchMode {
        case .filename: return "Search names"
        case .prompt: return "Search prompts"
        case .all: return "Search everything"
        case .imageText: return "Search text in images"
        }
    }

    private var searchPill: some View {
        @Bindable var vm = vm
        return HStack(spacing: 6) {
            // The magnifier is the Search Mode menu.
            Menu {
                SearchModeMenuContent(vm: vm)
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: vm.searchMode == .filename ? "magnifyingglass" : vm.searchMode.icon)
                        .font(.appIcon(13, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.appIcon(7, weight: .bold))
                }
                .foregroundStyle(vm.searchMode == .filename ? Color.appMuted : Color.appPrimaryText)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Search mode: \(vm.searchMode.displayName)")
            .accessibilityLabel("Search Mode")
            .accessibilityValue(vm.searchMode.displayName)

            SearchFieldView(text: $vm.searchQuery, placeholder: searchPlaceholder) {
                if vm.searchQuery.isEmpty { searchExpanded = false }
            }
            .onChange(of: vm.searchQuery) { _, _ in
                vm.updateContentSearch()
            }
            .accessibilityLabel("Search")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(minWidth: 150, idealWidth: searchWidth, maxWidth: searchWidth)
        .frame(height: 40)
        .background(Capsule().fill(Color.appPill))
        .overlay(Capsule().strokeBorder(Color.appLine, lineWidth: 1))
        .help("Search this folder (⌘F)")
    }

    // MARK: Compare, Refresh, New Folder

    /// Trailing end of the filter row: Compare (while 2–4 images or videos
    /// are selected), then Refresh and New Folder.
    private var folderTools: some View {
        HStack(spacing: 6) {
            if vm.compareSelectionPaths != nil {
                Button {
                    vm.compareImagesCommand()
                } label: {
                    Label("Compare", systemImage: "rectangle.split.2x1")
                        .font(.appSans(12, .semibold))
                        .foregroundStyle(Color.appChosenInk)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Capsule().fill(Color.appChosen))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Compare the selected images")
                .transition(.opacity)
                .padding(.trailing, 4)
            }
            SidebarRoundButton(symbol: "arrow.clockwise", label: "Refresh", help: "Refresh (⌘R)") {
                Task { await vm.refreshFolder() }
            }
            SidebarRoundButton(symbol: "folder.badge.plus", label: "New Folder", help: "New Folder (⇧⌘N)", enabled: vm.canCreateFolder) {
                vm.isShowingNewFolderPrompt = true
            }
        }
        .animation(.easeOut(duration: 0.15), value: vm.compareSelectionPaths != nil)
    }

    // MARK: Media switch, Filters, Sort

    private var mediaSwitch: some View {
        V2Segmented(
            options: BrowserMedia.allCases,
            selected: vm.filterConfig.media,
            onSelect: { media in
                vm.filterConfig.setMedia(media)
                vm.persistFilterConfig()
            },
            title: \.title,
            accessibilityLabel: "Media"
        )
        .fixedSize()
    }

    /// Active filters besides the media switch (a custom mix of file types
    /// counts once).
    private var filterCount: Int {
        let config = vm.filterConfig
        let customTypes = config.media == nil && config.activeCount > 0
            && !config.hiddenFileTypes.subtracting(FilterConfig.defaultHiddenFileTypes).isEmpty
        return (customTypes ? 1 : 0)
            + (config.filterMinRating > 0 ? 1 : 0)
            + (config.flagFilter != .all ? 1 : 0)
            + (config.labelFilter.isEmpty ? 0 : 1)
            + (config.colorFilter == nil ? 0 : 1)
    }

    private var filtersChip: some View {
        let count = filterCount
        return Menu {
            BrowserFilterMenuContent(vm: vm)
        } label: {
            V2ChipLabel(title: count > 0 ? "Filters · \(count)" : "Filters", icon: "line.3.horizontal.decrease")
                .overlay(Capsule().strokeBorder(count > 0 ? Color.appChosen : Color.clear, lineWidth: 1))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Rating, flag, colour, label and file type filters")
        .accessibilityLabel("Filters")
        .accessibilityValue(count > 0 ? "\(count) active" : "None active")
    }

    private struct SortChoice: Identifiable {
        let title: String
        let config: SortConfig
        var id: String { title }
    }

    private static let sortChoices: [SortChoice] = [
        SortChoice(title: "Newest first", config: SortConfig(field: .dateModified, direction: .desc)),
        SortChoice(title: "Oldest first", config: SortConfig(field: .dateModified, direction: .asc)),
        SortChoice(title: "Recently created", config: SortConfig(field: .dateCreated, direction: .desc)),
        SortChoice(title: "Name A–Z", config: SortConfig(field: .name, direction: .asc)),
        SortChoice(title: "Name Z–A", config: SortConfig(field: .name, direction: .desc)),
        SortChoice(title: "Highest rated", config: SortConfig(field: .rating, direction: .asc)),
        SortChoice(title: "Kind", config: SortConfig(field: .type, direction: .asc)),
        SortChoice(title: "Largest first", config: SortConfig(field: .size, direction: .desc)),
        SortChoice(title: "Custom order", config: SortConfig(field: .custom, direction: .asc)),
    ]

    private var sortTitle: String {
        var text: String
        if vm.isVirtualListingMode, vm.virtualListingRanked {
            text = vm.isInboxListingActive ? "Newest first" : "Most similar"
        } else if let choice = Self.sortChoices.first(where: { $0.config == vm.sortConfig }) {
            text = choice.title
        } else {
            let field = vm.sortConfig.field
            text = field.supportsDirection ? "\(field.title) \(vm.sortConfig.direction == .asc ? "↑" : "↓")" : field.title
        }
        if vm.groupBy != .none { text += " · by \(vm.groupBy.title)" }
        return text
    }

    private var sortChip: some View {
        Menu {
            if vm.isVirtualListingMode {
                Toggle(vm.isInboxListingActive ? "Inbox order (newest first)" : "Most similar first", isOn: Binding(
                    get: { vm.virtualListingRanked },
                    set: { if $0 { vm.restoreVirtualListingRank() } }
                ))
                Divider()
            }
            ForEach(Self.sortChoices) { choice in
                Toggle(choice.title, isOn: Binding(
                    get: { choice.config == vm.sortConfig && !(vm.isVirtualListingMode && vm.virtualListingRanked) },
                    set: { _ in
                        vm.sortConfig = choice.config
                        vm.persistSortConfig()
                    }
                ))
            }
            Divider()
            Menu("Group By") {
                GroupByMenuContent(vm: vm)
            }
            Menu("More Sort Options") {
                AllSortOptionsMenuContent(vm: vm)
            }
        } label: {
            V2ChipLabel(title: sortTitle, icon: "arrow.up.arrow.down")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Sort and group")
        .accessibilityLabel("Sort")
        .accessibilityValue(sortTitle)
    }
}
