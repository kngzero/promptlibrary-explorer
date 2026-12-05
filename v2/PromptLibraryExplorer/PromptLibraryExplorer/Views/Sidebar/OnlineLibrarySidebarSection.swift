import SwiftUI

/// Sidebar ▸ Art Official (v2, Main artboard): an "Online Library" row with
/// the library's total, and the web sources nested under it (Favorites,
/// Unsorted, Hidden and each web folder). Picking one opens the Online Library
/// page over the browser (Views/OnlineLibrary). The account itself is the card
/// pinned at the sidebar's bottom (SidebarAccountCard). Read-only throughout.
struct OnlineLibrarySidebarSection: View {
    /// Settings ▸ Art Official switch. On by default in v2.
    static let visibleKey = "sidebar.onlineLibrary.visible"

    @Environment(\.openWindow) private var openWindow
    @Bindable private var account = ArtOfficialAccount.shared
    @Bindable private var library = OnlineLibraryStore.shared
    @AppStorage("sidebar.onlineLibrary.expanded") private var isExpanded = true
    /// Folds the sources under the Online Library row.
    @AppStorage("sidebar.onlineLibrary.accountExpanded") private var sourcesExpanded = true

    var body: some View {
        Group {
            // The load task sits on this one row: on the Group it would run once per row.
            SidebarSectionHeader(title: "Art Official", isExpanded: $isExpanded)
                .listRowSeparator(.hidden)
                .selectionDisabled()
                .task(id: account.session?.userID) { await loadAccount() }

            if isExpanded {
                if account.isSignedIn {
                    libraryRow
                    if sourcesExpanded {
                        sourceRow(.favorites, icon: "heart")
                        sourceRow(.unsorted, icon: "tray")
                        sourceRow(.hidden, icon: "eye.slash")
                        ForEach(library.folders) { folder in
                            sourceRow(.folder(folder.id), icon: "folder.fill")
                        }
                    }
                } else {
                    Button {
                        openWindow(id: ArtOfficialSignInWindow.windowID)
                    } label: {
                        rowLabel(title: "Online Library", icon: "cloud", detail: "Sign in")
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                    .help("Sign in to see your Art Official library")
                }
            }
        }
    }

    private func loadAccount() async {
        guard account.isSignedIn else { return }
        if account.profile == nil { await account.refreshProfile() }
        if library.folders.isEmpty { await library.refreshFolders() }
        if library.libraryTotal == nil { await library.refreshLibraryTotal() }
    }

    // MARK: Rows

    private func rowLabel(title: String, icon: String, detail: String?, indent: CGFloat = 0, isChosen: Bool = false) -> some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: icon)
                .foregroundStyle(Color.appSidebarSecondaryText)
                .font(.appIcon(14))
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(title)
                .font(.appSidebarItem)
                .foregroundStyle(Color.appSidebarText)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if let detail {
                Text(detail)
                    .font(.appSans(11, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.appSidebarSecondaryText)
            }
        }
        .padding(.leading, indent)
        .padding(.vertical, AppSpacing.xs)
        .padding(.horizontal, AppSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .v2SidebarChosen(isChosen)
    }

    /// "Online Library  1,284": opens everything; its chevron folds the sources.
    private var libraryRow: some View {
        let isChosen = library.page == .all
        return HStack(spacing: 0) {
            Image(systemName: sourcesExpanded ? "chevron.down" : "chevron.right")
                .font(.appIcon(9, weight: .bold))
                .foregroundStyle(Color.appSidebarSecondaryText)
                .frame(width: 16, height: 20)
                .contentShape(Rectangle())
                .onTapGesture { sourcesExpanded.toggle() }
                .help(sourcesExpanded ? "Hide web folders" : "Show web folders")
                .accessibilityLabel(sourcesExpanded ? "Hide web folders" : "Show web folders")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { sourcesExpanded.toggle() }
            rowLabel(title: "Online Library", icon: "cloud", detail: library.libraryTotal?.formatted(), isChosen: isChosen)
                .onTapGesture { library.open(.all) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Online Library")
                .accessibilityValue(library.libraryTotal.map { "\($0) generations" } ?? "")
                .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { library.open(.all) }
        }
        .padding(.vertical, 2)
        .selectionDisabled()
    }

    private func sourceRow(_ source: OnlineLibraryFilter, icon: String) -> some View {
        let isChosen = library.page == source
        let title = library.title(for: source)
        return rowLabel(title: title, icon: icon, detail: nil, indent: 18, isChosen: isChosen)
            .padding(.leading, 16)
            .padding(.vertical, 2)
            .onTapGesture { library.open(source) }
            .selectionDisabled()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Online \(title)")
            .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { library.open(source) }
    }
}

/// The account card pinned at the sidebar's bottom (Main artboard): initials,
/// name, the plan with its colour dot, and credits. Its menu has refresh, the
/// web's plans page, Settings and Sign Out. Signed out, it offers sign-in.
struct SidebarAccountCard: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(ExplorerViewModel.self) private var vm
    @Bindable private var account = ArtOfficialAccount.shared

    var body: some View {
        Group {
            if account.isSignedIn {
                Menu {
                    Text(account.displayEmail ?? name)
                    Divider()
                    Button("Refresh Plan and Credits") { Task { await account.refreshProfile() } }
                    Button("Plans and Credits on the Web") {
                        NSWorkspace.shared.open(ArtOfficialConfig.webAppURL.appendingPathComponent("pricing"))
                    }
                    Button("Art Official Settings…") { vm.openSettings() }
                    Menu("Appearance") { AppearanceMenuContent(vm: vm) }
                    Divider()
                    Button("Sign Out") {
                        OnlineLibraryStore.shared.resetForSignOut()
                        Task { await account.signOut() }
                    }
                } label: {
                    card
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .accessibilityLabel("Art Official account, \(name)\(account.profile.map { ", \($0.plan.name) plan, \($0.creditsText) credits" } ?? "")")
            } else {
                Button {
                    openWindow(id: ArtOfficialSignInWindow.windowID)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "person.crop.circle")
                            .font(.appIcon(18))
                            .foregroundStyle(Color.appSidebarSecondaryText)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sign in")
                                .font(.appSans(13, .bold))
                                .foregroundStyle(Color.appPrimaryText)
                            Text("See your Online Library")
                                .font(.appSans(11))
                                .foregroundStyle(Color.appMuted)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous).fill(Color.appSurface))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var name: String {
        if let display = account.profile?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !display.isEmpty { return display }
        return account.displayEmail ?? "Art Official"
    }

    private var initials: String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "@" }).prefix(2)
        let letters = words.compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "AO" : letters
    }

    private var card: some View {
        HStack(spacing: 10) {
            Text(initials)
                .font(.appSans(12, .bold))
                .foregroundStyle(Color.appPrimaryText)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.appRaise2))
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.appSans(13, .bold))
                    .foregroundStyle(Color.appPrimaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let profile = account.profile {
                    HStack(spacing: 6) {
                        PlanDot(plan: profile.plan)
                        Text(profile.plan.name)
                            .font(.appSans(11))
                            .foregroundStyle(Color.appSecondaryText)
                    }
                }
            }
            Spacer(minLength: 4)
            if let profile = account.profile {
                Text(profile.creditsShortText)
                    .font(.appSans(13, .bold))
                    .monospacedDigit()
                    .foregroundStyle(Color.appCredit)
                    .help("\(profile.creditsText) credits")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous).fill(Color.appSurface))
        .contentShape(Rectangle())
    }
}

/// A plan's colour dot. Always shown next to the plan's name, never alone.
struct PlanDot: View {
    let plan: ArtOfficialPlan
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(plan.color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension ArtOfficialPlan {
    /// v2 plan colours: Spark grey, Creator fuchsia, Visionary cyan, Omnipotent amber.
    var color: Color {
        switch self {
        case .spark: return .planSpark
        case .creator: return .planCreator
        case .visionary: return .planVisionary
        case .omnipotent: return .planOmnipotent
        }
    }
}
