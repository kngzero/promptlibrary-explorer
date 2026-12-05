import SwiftUI

/// What the title bar's tools are for right now. The title bar always shows
/// the app's icon and name (TitlebarIdentityView); its tools follow the task.
/// Controls for one section (search, filters, sort, media) stay in that
/// section's own bar, and pages with their own header (Similar Images,
/// Compare, Map / Timeline, Trim, Online Library) keep their actions there.
enum TitlebarContext: Equatable {
    /// The browser, nothing selected: folder actions.
    case browsing
    /// One or more files to rate (the browser selection, or the focused file
    /// on Similar Images / Map / Timeline): stars, pick / reject, label.
    case rating(count: Int)
    /// The image editor: tools, undo / redo, compare, revert.
    case editing
    /// A page whose own header carries its actions.
    case page
}

extension ExplorerViewModel {
    var titlebarContext: TitlebarContext {
        if isEditorPageActive { return .editing }
        if isComparePageActive || isTrimPageActive || OnlineLibraryStore.shared.isPageOpen { return .page }
        let targets = cullTargets(for: .rating(0))
        if !targets.isEmpty { return .rating(count: targets.count) }
        if isSimilarImagesPageActive || isMapTimelinePageActive { return .page }
        return .browsing
    }
}

/// The title bar's trailing tools for the current `TitlebarContext`.
struct TitlebarContextTools: View {
    @Environment(ExplorerViewModel.self) private var vm

    var body: some View {
        switch vm.titlebarContext {
        case .browsing:
            browsingTools
        case let .rating(count):
            RatingTools(count: count)
        case .editing:
            if let session = vm.editorSession {
                EditorToolbar(session: session)
                    .fixedSize()
            }
        case .page:
            EmptyView()
        }
    }

    // MARK: Browsing

    private var browsingTools: some View {
        HStack(spacing: 4) {
            TitlebarIconButton(symbol: "folder.badge.plus", label: "Open Folder", help: "Open Folder (⌘O)") {
                Task { await vm.openFolder() }
            }
            TitlebarIconButton(symbol: "plus.rectangle.on.folder", label: "New Folder", help: "New Folder (⇧⌘N)", enabled: vm.canCreateFolder) {
                vm.isShowingNewFolderPrompt = true
            }
            TitlebarDivider()
            TitlebarIconButton(symbol: "arrow.uturn.backward", label: "Undo", help: vm.undoMenuTitle, enabled: vm.canUndoFolderAction) {
                Task { await vm.undoLastFolderAction() }
            }
            TitlebarIconButton(symbol: "arrow.uturn.forward", label: "Redo", help: vm.redoMenuTitle, enabled: vm.canRedoFolderAction) {
                Task { await vm.redoLastFolderAction() }
            }
        }
    }
}

/// Stars, Pick / Reject and a label menu for the files `cullTargets` names.
/// Same actions as the Cull menu and the bare keys (0–5, P, X, U, 6–9).
private struct RatingTools: View {
    @Environment(ExplorerViewModel.self) private var vm
    let count: Int

    private var targets: [FileEntry] { vm.cullTargets(for: .rating(0)) }

    /// The shared value when every target agrees, else nil (mixed).
    private func shared<T: Equatable>(_ value: (String) -> T) -> T? {
        let values = targets.map { value($0.path) }
        guard let first = values.first, values.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    var body: some View {
        let rating = shared { vm.rating(for: $0) }
        let flag = shared { vm.flag(for: $0) }
        let label = shared { FinderLabel(labelNumber: vm.labelNumber(for: $0)) }

        HStack(spacing: 6) {
            if count > 1 {
                Text("\(count) selected")
                    .font(.appSans(12, .semibold))
                    .foregroundStyle(Color.appMuted)
                    .padding(.trailing, 4)
            }

            StarRatingView(rating: rating ?? 0, size: 13, fillColor: .appCredit) { stars in
                vm.performCullAction(.rating(stars))
            }
            .help(rating == nil ? "Rating (mixed) · keys 0–5" : "Rating · keys 0–5")

            TitlebarDivider()

            TitlebarIconButton(
                symbol: flag == .pick ? "flag.fill" : "flag",
                label: flag == .pick ? "Unflag" : "Pick",
                help: flag == .pick ? "Unflag (U)" : "Pick (P)",
                tint: flag == .pick ? Color.appPrimaryText : nil
            ) {
                vm.performCullAction(.flag(flag == .pick ? .unflagged : .pick))
            }
            TitlebarIconButton(
                symbol: flag == .reject ? "xmark.circle.fill" : "xmark.circle",
                label: flag == .reject ? "Unflag" : "Reject",
                help: flag == .reject ? "Unflag (U)" : "Reject (X)",
                tint: flag == .reject ? Color.appPrimaryText : nil
            ) {
                vm.performCullAction(.flag(flag == .reject ? .unflagged : .reject))
            }

            Menu {
                ForEach(FinderLabel.menuOrder) { option in
                    Button {
                        vm.performCullAction(.label(option))
                    } label: {
                        Label {
                            Text(option.menuTitle)
                        } icon: {
                            Image(nsImage: option.menuSwatch)
                        }
                    }
                }
                Divider()
                Button("No Label") { vm.performCullAction(.label(.none)) }
            } label: {
                Group {
                    if let label, label != .none {
                        Image(nsImage: label.menuSwatch)
                    } else {
                        Image(systemName: "circle.dashed")
                            .font(.appIcon(13, weight: .medium))
                            .foregroundStyle(Color.appSecondaryText)
                    }
                }
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Colour label · keys 6–9")
            .accessibilityLabel("Colour Label")
        }
    }
}

private struct TitlebarIconButton: View {
    let symbol: String
    let label: String
    let help: String
    var enabled = true
    var tint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.appIcon(13, weight: .medium))
                .foregroundStyle(tint ?? Color.appSecondaryText)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(help)
        .accessibilityLabel(label)
    }
}

private struct TitlebarDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.appLine)
            .frame(width: 1, height: 16)
            .padding(.horizontal, 4)
            .accessibilityHidden(true)
    }
}
