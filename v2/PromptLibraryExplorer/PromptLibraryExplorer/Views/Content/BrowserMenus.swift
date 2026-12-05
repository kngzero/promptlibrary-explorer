import SwiftUI

// Menu contents shared by the browser's section bar (BrowserHeaderView) and
// the menu bar (View ▸ Filter, View ▸ Appearance, Edit ▸ Search Mode), so the
// same choices are reachable with or without the bar on screen.

/// File types, rating, flag, colour and label filters.
struct BrowserFilterMenuContent: View {
    @Bindable var vm: ExplorerViewModel

    var body: some View {
        Button("Clear All Filters") { vm.clearAllFilters() }
            .disabled(!vm.hasActiveFilters)

        Divider()

        Menu("Minimum Rating") {
            Toggle("Any Rating", isOn: ratingBinding(0))
            Divider()
            ForEach(1...5, id: \.self) { stars in
                Toggle(String(repeating: "★", count: stars) + (stars < 5 ? " and up" : ""), isOn: ratingBinding(stars))
            }
        }

        Menu("Flag") {
            ForEach(FlagFilter.allCases) { option in
                Toggle(option.title, isOn: Binding(
                    get: { vm.filterConfig.flagFilter == option },
                    set: { _ in
                        vm.filterConfig.flagFilter = option
                        vm.persistFilterConfig()
                    }
                ))
                if option == .all {
                    Divider()
                }
            }
        }

        Menu("Colour") {
            Button(vm.filterConfig.colorFilter == nil ? "Filter by Colour…" : "Edit Colour Filter…") {
                // Let the menu close before the popover anchors to its button.
                DispatchQueue.main.async { vm.colorFilterPopoverOpen = true }
            }
            if let filter = vm.filterConfig.colorFilter {
                Text("Showing \(filter.summary)")
                Button("Clear Colour Filter") { vm.setColorFilter(nil) }
            }
        }

        Menu("Label") {
            Button("Any Label") {
                vm.filterConfig.labelFilter = []
                vm.persistFilterConfig()
            }
            .disabled(vm.filterConfig.labelFilter.isEmpty)

            Divider()

            ForEach(FinderLabel.menuOrder + [.none]) { label in
                Toggle(isOn: labelFilterBinding(for: label)) {
                    Label {
                        Text(label == .none ? "No Label" : label.title)
                    } icon: {
                        Image(nsImage: label.menuSwatch)
                    }
                }
            }
        }

        Menu("Hide File Types") {
            Button("Show All File Types") {
                vm.filterConfig.hiddenFileTypes.removeAll()
                vm.persistFilterConfig()
            }
            .disabled(vm.filterConfig.hiddenFileTypes.isEmpty)

            Divider()

            Toggle(FileTypeFilter.plib.displayName, isOn: hiddenBinding(for: .plib))
            Toggle(FileTypeFilter.aoe.displayName, isOn: hiddenBinding(for: .aoe))
            Toggle(FileTypeFilter.moodboard.displayName, isOn: hiddenBinding(for: .moodboard))
            Toggle(FileTypeFilter.story.displayName, isOn: hiddenBinding(for: .story))

            Divider()

            Toggle(FileTypeFilter.png.displayName, isOn: hiddenBinding(for: .png))
            Toggle(FileTypeFilter.jpg.displayName, isOn: hiddenBinding(for: .jpg))
            Toggle(FileTypeFilter.webp.displayName, isOn: hiddenBinding(for: .webp))
            Toggle(FileTypeFilter.gif.displayName, isOn: hiddenBinding(for: .gif))
            Toggle(FileTypeFilter.otherImages.displayName, isOn: hiddenBinding(for: .otherImages))

            Divider()

            Toggle(FileTypeFilter.video.displayName, isOn: hiddenBinding(for: .video))
            Toggle(FileTypeFilter.audio.displayName, isOn: hiddenBinding(for: .audio))

            Divider()

            Toggle(FileTypeFilter.unsupported.displayName, isOn: hiddenBinding(for: .unsupported))
        }
    }

    private func ratingBinding(_ stars: Int) -> Binding<Bool> {
        Binding(
            get: { vm.filterConfig.filterMinRating == stars },
            set: { _ in
                vm.filterConfig.filterMinRating = stars
                vm.persistFilterConfig()
            }
        )
    }

    /// Label filter membership: shows items with any of the checked labels.
    private func labelFilterBinding(for label: FinderLabel) -> Binding<Bool> {
        Binding(
            get: { vm.filterConfig.labelFilter.contains(label.rawValue) },
            set: { isOn in
                if isOn {
                    vm.filterConfig.labelFilter.insert(label.rawValue)
                } else {
                    vm.filterConfig.labelFilter.remove(label.rawValue)
                }
                vm.persistFilterConfig()
            }
        )
    }

    /// Checked = the type is hidden.
    private func hiddenBinding(for fileType: FileTypeFilter) -> Binding<Bool> {
        Binding(
            get: { vm.filterConfig.hides(fileType) },
            set: {
                vm.filterConfig.setHidden($0, for: fileType)
                vm.persistFilterConfig()
            }
        )
    }
}

/// File name / prompt / all / text in images.
struct SearchModeMenuContent: View {
    @Bindable var vm: ExplorerViewModel

    var body: some View {
        ForEach(SearchMode.allCases, id: \.self) { mode in
            Toggle(isOn: Binding(
                get: { vm.searchMode == mode },
                set: { _ in
                    vm.searchMode = mode
                    vm.persistSearchMode()
                    vm.updateContentSearch()
                }
            )) {
                Label(mode.displayName, systemImage: mode.icon)
            }
        }
    }
}

/// Group By choices.
struct GroupByMenuContent: View {
    @Bindable var vm: ExplorerViewModel

    var body: some View {
        ForEach(GroupByField.allCases) { field in
            Toggle(field.title, isOn: Binding(
                get: { vm.groupBy == field },
                set: { _ in vm.groupBy = field }
            ))
            if field == .none {
                Divider()
            }
        }
    }
}

/// Every sort field and direction (the sort chip leads with curated choices).
struct AllSortOptionsMenuContent: View {
    @Bindable var vm: ExplorerViewModel

    var body: some View {
        ForEach(Array(Self.fields.enumerated()), id: \.element) { index, field in
            if index > 0 {
                Divider()
            }
            if field.supportsDirection {
                ForEach([SortDirection.asc, SortDirection.desc], id: \.self) { direction in
                    sortToggle("\(field.title) (\(Self.directionLabel(field, direction)))", SortConfig(field: field, direction: direction))
                }
            } else {
                sortToggle(field.title, SortConfig(field: field, direction: .asc))
            }
        }
    }

    private func sortToggle(_ title: String, _ config: SortConfig) -> some View {
        Toggle(title, isOn: Binding(
            get: { vm.sortConfig == config && !(vm.isVirtualListingMode && vm.virtualListingRanked) },
            set: { _ in
                vm.sortConfig = config
                vm.persistSortConfig()
            }
        ))
    }

    /// Every sort field, with Custom Order kept at the bottom.
    static var fields: [SortField] {
        SortField.allCases.filter { $0 != .custom } + [.custom]
    }

    /// Menu wording for a sort direction. Rating's `.asc` has always meant
    /// high-to-low in this app, so it keeps that wording.
    static func directionLabel(_ field: SortField, _ direction: SortDirection) -> String {
        let asc = direction == .asc
        switch field {
        case .rating:
            return asc ? "High-Low" : "Low-High"
        case .flag:
            return asc ? "Picks First" : "Rejects First"
        case .label:
            return asc ? "Finder Order" : "Reverse Order"
        case .dateModified, .dateCreated, .captureDate:
            return asc ? "Oldest First" : "Newest First"
        case .size:
            return asc ? "Smallest First" : "Largest First"
        default:
            return asc ? "A-Z" : "Z-A"
        }
    }
}

/// System / Dark / Light.
struct AppearanceMenuContent: View {
    @Bindable var vm: ExplorerViewModel

    var body: some View {
        ForEach(AppAppearanceMode.allCases) { mode in
            Toggle(mode.title, isOn: Binding(
                get: { vm.appearanceMode == mode },
                set: { _ in
                    vm.appearanceMode = mode
                    vm.persistAppearanceMode()
                    mode.applyToApp()
                }
            ))
        }
    }
}
