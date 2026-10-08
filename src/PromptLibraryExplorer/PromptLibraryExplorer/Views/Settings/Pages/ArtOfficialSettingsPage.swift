import SwiftUI

/// Settings ▸ Art Official: account sign-in, the online library's backup
/// folder, and its local cache. Read-only against the server throughout.
struct ArtOfficialSettingsPage: View {
    @Bindable private var account = ArtOfficialAccount.shared
    @Bindable private var library = OnlineLibraryStore.shared

    var body: some View {
        if account.isSignedIn {
            AccountCard(account: account, library: library)
        } else {
            ArtOfficialSignInCard(account: account)
        }

        SettingsCard(title: "Online Library", icon: "photo.on.rectangle.angled") {
            Text("Browse the images and videos you generated on app.artofficial.world (sidebar ▸ Online Library), and download them into a folder on this Mac. The app only reads your library; it never changes or deletes anything online.")
                .font(.appCallout)
                .foregroundStyle(Color.appMuted)
                .fixedSize(horizontal: false, vertical: true)

            OnlineLibraryDestinationRow(library: library)

            SettingsToggleRow(
                title: "Save reference images with downloads",
                detail: "Each generation's reference images go in a References folder beside it.",
                isOn: $library.saveReferences
            )

            SettingsToggleRow(
                title: "Include hidden generations in Back Up All New",
                detail: "Browsing always shows them under Online Library ▸ Hidden.",
                isOn: $library.includeHidden
            )

            HStack(spacing: AppSpacing.md) {
                SettingsFilledButton(title: "Open Online Library", isEnabled: account.isSignedIn) {
                    OnlineLibraryStore.shared.open(.all)
                    ModalKeyGuard.mainBrowserWindow?.makeKeyAndOrderFront(nil)
                }
                Button("Back Up All New") { library.backUpAllNew() }
                    .buttonStyle(AppLabeledButtonStyle())
                    .disabled(!account.isSignedIn || library.isDownloading)
            }

            if let progress = library.progress {
                OnlineLibraryProgressRow(progress: progress) { library.cancelDownloads() }
            } else if library.outcome != nil {
                OnlineLibraryOutcomeBanner(library: library)
            }
        }

        SettingsCard(title: "Online Cache", icon: "internaldrive") {
            SettingsStatRow(label: "Thumbnails", detail: "Grid previews", value: size(library.cacheUsage?.thumbnailBytes))
            SettingsStatRow(label: "Originals", detail: "Full-size files already downloaded", value: size(library.cacheUsage?.originalBytes))
            SettingsFootnote("Generated files never change, so each one is downloaded only once and reused from here for previews, downloads and backups. Files saved to your download folder are clones of these on the same disk, so they take no extra space. Clearing removes only this cache; saved files and your online library are not touched, and cleared files download again the next time they're needed.")
            Button("Clear Online Cache") {
                Task { await library.clearCache() }
            }
            .buttonStyle(AppLabeledButtonStyle())
            .disabled((library.cacheUsage?.totalBytes ?? 0) == 0 || library.isDownloading)
        }
        .task { await library.refreshCacheSize() }
        .onChange(of: library.isDownloading) { _, downloading in
            if !downloading { Task { await library.refreshCacheSize() } }
        }
    }

    private func size(_ bytes: Int64?) -> String {
        bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…"
    }
}

private struct AccountCard: View {
    let account: ArtOfficialAccount
    let library: OnlineLibraryStore

    var body: some View {
        SettingsCard(title: "Account", icon: "person.crop.circle") {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                if let name = account.profile?.displayName, !name.isEmpty {
                    Text(name)
                        .font(.appIcon(17, weight: .semibold))
                        .foregroundStyle(Color.appPrimaryText)
                }
                if let email = account.displayEmail {
                    Text(email)
                        .font(.appBody)
                        .foregroundStyle(Color.appMuted)
                }
            }

            if let profile = account.profile {
                SettingsStatRow(label: "Plan", detail: renewalText(profile), value: profile.tierTitle)
                SettingsStatRow(label: "Credits", detail: "Remaining", value: profile.creditsText)
            } else if account.isWorking {
                ProgressView().controlSize(.small)
            }

            if let error = account.lastError {
                SettingsResultBanner(message: error, tone: .error)
            }

            HStack(spacing: AppSpacing.md) {
                Button("Refresh") {
                    Task { await account.refreshProfile() }
                }
                .buttonStyle(AppLabeledButtonStyle())
                .disabled(account.isWorking)
                Button("Manage on artofficial.world") {
                    NSWorkspace.shared.open(ArtOfficialConfig.webAppURL)
                }
                .buttonStyle(AppLabeledButtonStyle())
                Spacer(minLength: 0)
                Button("Sign Out") {
                    library.resetForSignOut()
                    Task { await account.signOut() }
                }
                .buttonStyle(AppLabeledButtonStyle())
            }

            if let refreshed = account.profileRefreshedAt {
                Text("Updated \(refreshed.formatted(date: .omitted, time: .shortened))")
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
            }
        }
        .task {
            if account.profile == nil { await account.refreshProfile() }
        }
    }

    private func renewalText(_ profile: ArtOfficialProfile) -> String {
        guard let date = profile.renewalDate else { return "Current tier" }
        return "Renews \(date.formatted(date: .abbreviated, time: .omitted))"
    }
}

/// Signed out: the same form as the sign-in window, in a settings card.
private struct ArtOfficialSignInCard: View {
    let account: ArtOfficialAccount

    var body: some View {
        SettingsCard(title: "Sign In", icon: "person.crop.circle") {
            Text("Use your app.artofficial.world account to see your plan and credits and to download your online library.")
                .font(.appCallout)
                .foregroundStyle(Color.appMuted)
                .fixedSize(horizontal: false, vertical: true)
            ArtOfficialSignInForm(account: account)
                .frame(maxWidth: 380)
        }
    }
}

struct OnlineLibraryDestinationRow: View {
    @Bindable var library: OnlineLibraryStore

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Download to")
                .font(.appCaptionEmphasis)
                .foregroundStyle(Color.appMuted)
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: "folder")
                    .foregroundStyle(Color.appAccent)
                Text(library.destination.path(percentEncoded: false))
                    .font(.appMono)
                    .foregroundStyle(Color.appPrimaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: AppSpacing.sm)
                Button("Choose…", action: choose)
                    .buttonStyle(AppLabeledButtonStyle())
                    .disabled(library.isDownloading)
                Button("Show in Finder") {
                    let url = library.destination
                    if FileManager.default.fileExists(atPath: url.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                .buttonStyle(AppLabeledButtonStyle())
            }
            Text("Each web folder becomes a subfolder; the rest go in Unsorted. Files already saved here are skipped.")
                .font(.appCaption)
                .foregroundStyle(Color.appMuted)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose where your online library is downloaded."
        panel.directoryURL = library.destination.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url {
            library.destination = url
        }
    }
}

struct OnlineLibraryProgressRow: View {
    let progress: OnlineLibraryStore.Progress
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            if progress.total > 0 {
                ProgressView(value: Double(progress.completed), total: Double(progress.total))
                    .tint(Color.appAccent)
                    .frame(maxWidth: 220)
                Text("\(progress.label) \(progress.completed) of \(progress.total)")
            } else {
                ProgressView().controlSize(.small)
                Text(progress.label + "…")
            }
            Spacer(minLength: 0)
            Button("Stop", action: cancel)
                .buttonStyle(AppLabeledButtonStyle())
        }
        .font(.appCallout.monospacedDigit())
        .foregroundStyle(Color.appMuted)
    }
}

/// The last download's result, with a close button. It also clears itself after a few seconds.
struct OnlineLibraryOutcomeBanner: View {
    let library: OnlineLibraryStore

    var body: some View {
        if let outcome = library.outcome {
            SettingsResultBanner(message: outcome.message, tone: outcome.isError ? .error : .success)
                .overlay(alignment: .topTrailing) {
                    Button {
                        library.dismissOutcome()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.appIcon(10, weight: .bold))
                    }
                    .buttonStyle(AppIconButtonStyle(width: 20, height: 20, cornerRadius: AppRadius.sm, showsRestingChrome: false))
                    .accessibilityLabel("Dismiss")
                    .padding(AppSpacing.sm)
                }
                .transition(.opacity)
        }
    }
}
