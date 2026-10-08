import SwiftUI

/// Sidebar ▸ Online Library: the Art Official account.
///
/// Signed out, a Sign In… row opens the sign-in window. Signed in, the user's
/// name with their online sources nested under it (All, Favorites, Unsorted and
/// Hidden and each web folder), then Sign Out. Picking a source opens the Online Library
/// page over the browser (Views/OnlineLibrary). Read-only throughout.
struct OnlineLibrarySidebarSection: View {
    @Environment(\.openWindow) private var openWindow
    @Bindable private var account = ArtOfficialAccount.shared
    @Bindable private var library = OnlineLibraryStore.shared
    @AppStorage("sidebar.onlineLibrary.expanded") private var isExpanded = true
    @AppStorage("sidebar.onlineLibrary.accountExpanded") private var accountExpanded = true

    var body: some View {
        Group {
            // The load task sits on this one row: on the Group it would run once per row.
            SidebarSectionHeader(title: "Online Library", isExpanded: $isExpanded)
                .listRowSeparator(.hidden)
                .selectionDisabled()
                .task(id: account.session?.userID) { await loadAccount() }

            if isExpanded {
                if account.isSignedIn {
                    accountRow

                    if accountExpanded {
                        sourceRow(.all, icon: "square.grid.2x2")
                        sourceRow(.favorites, icon: "heart")
                        sourceRow(.unsorted, icon: "tray")
                        sourceRow(.hidden, icon: "eye.slash")
                        ForEach(library.folders) { folder in
                            sourceRow(.folder(folder.id), icon: "folder.fill")
                        }
                    }

                    actionRow("Sign Out", icon: "rectangle.portrait.and.arrow.right") {
                        library.resetForSignOut()
                        Task { await account.signOut() }
                    }
                } else {
                    actionRow("Sign In…", icon: "person.crop.circle.badge.plus") {
                        openWindow(id: ArtOfficialSignInWindow.windowID)
                    }
                }
            }
        }
    }

    private func loadAccount() async {
        guard account.isSignedIn else { return }
        if account.profile == nil { await account.refreshProfile() }
        if library.folders.isEmpty { await library.refreshFolders() }
    }

    private var accountName: String {
        if let name = account.profile?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        return account.displayEmail ?? "Art Official"
    }

    // MARK: Rows

    /// The user's name; its chevron folds the sources nested under it.
    private var accountRow: some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: accountExpanded ? "chevron.down" : "chevron.right")
                .font(.appIcon(10, weight: .semibold))
                .foregroundStyle(Color.appSidebarSecondaryText)
                .frame(width: 20, height: 20)

            Image(systemName: "person.crop.circle.fill")
                .foregroundStyle(Color.appAccent)
                .font(.appIcon(14))
                .accessibilityHidden(true)

            Text(accountName)
                .font(.appSidebarItemEmphasis)
                .foregroundStyle(Color.appSidebarText)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 0)
        }
        .padding(.vertical, AppSpacing.xs)
        .padding(.horizontal, AppSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { accountExpanded.toggle() }
        .help(account.displayEmail ?? accountName)
        .selectionDisabled()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Art Official account, \(accountName)")
        .accessibilityValue(accountExpanded ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { accountExpanded.toggle() }
    }

    private func sourceRow(_ source: OnlineLibraryFilter, icon: String) -> some View {
        let isSelected = library.page == source
        let title = library.title(for: source)
        return HStack(spacing: AppSpacing.md) {
            Color.clear.frame(width: 20, height: 20)

            Image(systemName: icon)
                .foregroundStyle(isSelected ? Color.appAccent : Color.appSidebarSecondaryText)
                .font(.appIcon(14))
                .frame(width: 18)
                .accessibilityHidden(true)

            Text(title)
                .font(.appSidebarItem)
                .foregroundStyle(isSelected ? Color.appPrimaryText : Color.appSidebarText)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 0)
        }
        .padding(.leading, 14)
        .padding(.vertical, AppSpacing.xs)
        .padding(.horizontal, AppSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: AppRadius.md)
                .fill(isSelected ? Color.appSelected : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { library.open(source) }
        .selectionDisabled()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Online \(title)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { library.open(source) }
    }

    private func actionRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: AppSpacing.md) {
                Image(systemName: icon)
                    .foregroundStyle(Color.appSidebarSecondaryText)
                    .frame(width: 18)

                Text(title)
                    .font(.appSidebarItem)
                    .foregroundStyle(Color.appSidebarSecondaryText)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, AppSpacing.xxs)
        .padding(.horizontal, AppSpacing.sm)
    }
}
