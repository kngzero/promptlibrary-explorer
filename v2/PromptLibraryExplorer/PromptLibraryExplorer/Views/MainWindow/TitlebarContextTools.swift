import SwiftUI

/// What the title bar's tools are for right now. The title bar always shows
/// the app's icon and name, centred on the window (TitlebarIdentityView), and
/// otherwise stays clear: folder actions live at the top of the sidebar
/// (SidebarToolbar), rating / flags / labels in the browser's status bar
/// (CullingTools), and section controls in each section's own bar. Pages with
/// their own header (Similar Images, Compare, Map / Timeline, Trim, Online
/// Library) keep their actions there. Only the image editor adds a tool here:
/// show / hide its inspector.
enum TitlebarContext: Equatable {
    /// The image editor: the inspector toggle.
    case editing
    /// Anything else: no tools.
    case none
}

extension ExplorerViewModel {
    var titlebarContext: TitlebarContext {
        isEditorPageActive ? .editing : .none
    }
}

/// The title bar's trailing tools for the current `TitlebarContext`.
struct TitlebarContextTools: View {
    @Environment(ExplorerViewModel.self) private var vm

    var body: some View {
        switch vm.titlebarContext {
        case .editing:
            if let session = vm.editorSession {
                TitlebarIconButton(
                    symbol: "sidebar.right",
                    label: session.isInspectorVisible ? "Hide Inspector" : "Show Inspector",
                    help: "Show / hide the inspector",
                    tint: session.isInspectorVisible ? Color.appPrimaryText : nil
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        session.isInspectorVisible.toggle()
                    }
                }
            }
        case .none:
            EmptyView()
        }
    }
}

/// Stars, Pick / Reject and a label menu for the files `cullTargets` names,
/// centred in the browser's status bar while files are selected.
/// Same actions as the Cull menu and the bare keys (0–5, P, X, U, 6–9).
struct CullingTools: View {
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
            if count > 0 {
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

struct TitlebarIconButton: View {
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

struct TitlebarDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.appLine)
            .frame(width: 1, height: 16)
            .padding(.horizontal, 4)
            .accessibilityHidden(true)
    }
}
