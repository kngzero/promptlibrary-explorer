import SwiftUI

/// Settings ▸ Art Official: account sign-in, the online library's backup
/// folder, and its local cache. Read-only against the server throughout.
struct ArtOfficialSettingsPage: View {
    @Bindable private var account = ArtOfficialAccount.shared
    @Bindable private var library = OnlineLibraryStore.shared
    @AppStorage(OnlineLibrarySidebarSection.visibleKey) private var showInSidebar = true

    var body: some View {
        if account.isSignedIn {
            AccountCard(account: account, library: library)
        } else {
            ArtOfficialSignInCard(account: account)
        }

        SettingsCard(title: "Online Library", icon: "photo.on.rectangle.angled") {
            Text("Browse the images, videos and audio you made on app.artofficial.world, and save them into a folder on this Mac. Explorer only reads your library; it never changes or deletes anything online, and it never spends credits.")
                .font(.appCallout)
                .foregroundStyle(Color.appMuted)
                .fixedSize(horizontal: false, vertical: true)

            SettingsToggleRow(
                title: "Show the Online Library in the sidebar",
                detail: "With your web folders under it.",
                isOn: $showInSidebar
            )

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

        BetaImportCard()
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
            HStack(spacing: 14) {
                Text(initials)
                    .font(.appSans(14, .bold))
                    .foregroundStyle(Color.appPrimaryText)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.appRaise2))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(primaryLine)
                        .font(.appSans(14, .bold))
                        .foregroundStyle(Color.appPrimaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let secondary = secondaryLine {
                        Text(secondary)
                            .font(.appCallout)
                            .foregroundStyle(Color.appMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: AppSpacing.md)
                Button("Sign out") {
                    library.resetForSignOut()
                    Task { await account.signOut() }
                }
                .buttonStyle(AppLabeledButtonStyle(height: 40, horizontalPadding: 16))
            }

            if let profile = account.profile {
                HStack(alignment: .top, spacing: 10) {
                    PlanTile(profile: profile)
                    CreditsTile(profile: profile)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else if account.isWorking {
                ProgressView().controlSize(.small)
            }

            if let error = account.lastError {
                SettingsResultBanner(message: error, tone: .error)
            }

            HStack(spacing: AppSpacing.md) {
                Button("Open plans and credits on the web") {
                    NSWorkspace.shared.open(ArtOfficialConfig.webAppURL.appendingPathComponent("pricing"))
                }
                .buttonStyle(AppLabeledButtonStyle())
                Button("Refresh") {
                    Task { await account.refreshProfile() }
                }
                .buttonStyle(AppLabeledButtonStyle())
                .disabled(account.isWorking)
                Spacer(minLength: 0)
                if let refreshed = account.profileRefreshedAt {
                    Text("Updated \(refreshed.formatted(date: .omitted, time: .shortened))")
                        .font(.appCaption)
                        .foregroundStyle(Color.appMuted)
                }
            }
        }
        .task {
            if account.profile == nil { await account.refreshProfile() }
        }
    }

    private var name: String? {
        let trimmed = account.profile?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private var primaryLine: String { name ?? account.displayEmail ?? "Art Official account" }
    private var secondaryLine: String? { name == nil ? nil : account.displayEmail }

    private var initials: String {
        let source = name ?? account.displayEmail ?? "A"
        let words = source.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "@" }).prefix(2)
        let letters = words.compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "A" : letters
    }
}

/// The plan, named in words with its colour as a second cue, plus what happens next:
/// a gift's end date (then Spark) or a paid plan's renewal.
struct PlanTile: View {
    let profile: ArtOfficialProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsEyebrow("Plan")
            HStack(spacing: 8) {
                PlanDot(plan: profile.plan, size: 10)
                Text(profile.plan.name)
                    .font(.appSans(16, .bold))
                    .foregroundStyle(Color.appPrimaryText)
            }
            if let note = Self.note(for: profile) {
                Text(note)
                    .font(.appCallout)
                    .foregroundStyle(Color.appSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: AppRadius.tile).fill(profile.plan.color.opacity(0.10)))
        .accessibilityElement(children: .combine)
    }

    static func note(for profile: ArtOfficialProfile) -> String? {
        if let ends = profile.giftExpiryDate {
            return "Gifted until \(ends.formatted(date: .abbreviated, time: .omitted)). After that you move to Spark unless you subscribe."
        }
        if let renews = profile.renewalDate {
            return "Renews \(renews.formatted(date: .abbreviated, time: .omitted)). Manage it on the web."
        }
        return profile.plan == .spark ? "Free plan. Upgrade on the web for more credits and models." : nil
    }
}

struct CreditsTile: View {
    let profile: ArtOfficialProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsEyebrow("Credits")
            Text(profile.creditsText)
                .font(.appSans(16, .bold))
                .monospacedDigit()
                .foregroundStyle(Color.appCredit)
            Text("Explorer reads your library only. Generating happens on the web.")
                .font(.appCallout)
                .foregroundStyle(Color.appSecondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: AppRadius.tile).fill(Color.appBackground))
        .accessibilityElement(children: .combine)
    }
}

/// Settings ▸ Art Official ▸ Beta: bring v1's curation across once (V1ImportService).
private struct BetaImportCard: View {
    @State private var isImporting = false
    @State private var result: (message: String, isError: Bool)?
    @State private var lastImport = V1ImportService.lastImport

    var body: some View {
        SettingsCard(title: "Beta", icon: "sparkles") {
            HStack(alignment: .center, spacing: AppSpacing.xl) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Bring in collections, tags and ratings from Explorer v1")
                        .font(.appSans(13, .semibold))
                        .foregroundStyle(Color.appPrimaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Copies them once, with favorites, flags and smart folders. Explorer v1 keeps its own and is not changed. Settings ▸ Data ▸ Undo Import puts this beta back.")
                        .font(.appCallout)
                        .foregroundStyle(Color.appMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(isImporting ? "Importing…" : "Import") { runImport() }
                    .buttonStyle(AppLabeledButtonStyle(height: 40, horizontalPadding: 18))
                    .disabled(isImporting || !V1ImportService.isV1Available)
            }
            if let result {
                SettingsResultBanner(message: result.message, tone: result.isError ? .error : .success)
            } else if !V1ImportService.isV1Available {
                SettingsFootnote("Explorer v1's library wasn't found on this Mac.")
            } else if let lastImport {
                Text("Last imported \(lastImport.formatted(date: .abbreviated, time: .shortened)).")
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
            }
        }
    }

    private func runImport() {
        isImporting = true
        defer { isImporting = false }
        do {
            let summary = try V1ImportService.importFromV1()
            result = (summary.message, false)
            lastImport = V1ImportService.lastImport
        } catch {
            result = ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription, true)
        }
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
