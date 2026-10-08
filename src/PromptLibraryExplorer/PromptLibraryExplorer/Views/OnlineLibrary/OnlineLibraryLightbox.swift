import AVKit
import SwiftUI

/// The Online Library's lightbox: the focused online item across the whole
/// window, laid out like the browser's lightbox (Views/Lightbox). The media fills
/// the viewport with the ‹ › arrows floating over it, and a Details sidebar holds
/// the item's cards with actions at the bottom.
///
/// Keys come from the main window's monitor via `OnlineLibraryStore.handleKey`:
/// ← → step, Space / Return / Esc close. Read-only, like the rest of the page.
struct OnlineLibraryLightbox: View {
    let item: OnlineLibraryStore.Item

    @Bindable private var library = OnlineLibraryStore.shared
    @Environment(ExplorerViewModel.self) private var explorer

    @State private var image: NSImage?
    @State private var player: AVPlayer?
    @State private var isLoading = true

    // The browser lightbox's measurements.
    private let detailsSidebarWidth: CGFloat = 320
    private let viewportPadding: CGFloat = 18
    private let navArrowSize: CGFloat = 40
    private var navArrowInset: CGFloat { viewportPadding + AppSpacing.lg }

    var body: some View {
        HStack(spacing: 0) {
            viewport
            detailsSidebar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appCanvasBackground)
        .compositingGroup()
        .task(id: item.id) { await load() }
        .onDisappear { player?.pause() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Online preview, \(item.fileName)")
    }

    private func load() async {
        player?.pause()
        player = nil
        isLoading = true
        image = await library.thumbnail(for: item)
        if item.isVideo {
            // The clip is downloaded once into the online cache, then played from there.
            if let url = await library.original(item.path) { player = AVPlayer(url: url) }
        } else if let full = await library.previewImage(for: item) {
            image = full
        }
        isLoading = false
    }

    // MARK: Viewport

    private var viewport: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(viewportPadding)
            } else if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(viewportPadding)
            }
            if isLoading {
                ProgressView().controlSize(.small)
            }

            HStack {
                navArrow(systemName: "chevron.left", label: "Previous Item") { library.moveFocus(by: -1) }
                    .disabled((library.focusedIndex ?? 0) == 0)
                Spacer()
                navArrow(systemName: "chevron.right", label: "Next Item") { library.moveFocus(by: 1) }
                    .disabled((library.focusedIndex ?? 0) >= library.items.count - 1)
            }
            // Over the media, fully inside its edge.
            .padding(.horizontal, navArrowInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private func navArrow(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.appLargeTitle)
                .foregroundStyle(Color.appPrimaryText)
                .frame(width: navArrowSize, height: navArrowSize)
                // Floats over the image, so it needs to read on light and busy pixels.
                .background(Color.appOverlaySurface.opacity(0.88), in: Circle())
                .overlay(Circle().strokeBorder(Color.appOverlayStroke, lineWidth: 1))
                .shadow(color: Color.appShadowColor, radius: 6, y: 2)
        }
        .buttonStyle(AppAdaptiveButtonStyle())
        .accessibilityLabel(label)
    }

    // MARK: Details sidebar

    private var detailsSidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: AppSpacing.md) {
                Text("Details")
                    .font(.appIcon(16, weight: .semibold))
                    .foregroundStyle(Color.appPrimaryText)
                if let index = library.focusedIndex {
                    Text("\(index + 1) of \(library.items.count)\(library.canLoadMore ? "+" : "")")
                        .font(.appCaption.monospacedDigit())
                        .foregroundStyle(Color.appMuted)
                }
                Spacer()
                Button {
                    library.previewOpen = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.appIcon(14, weight: .medium))
                        .foregroundStyle(Color.appPrimaryText.opacity(0.9))
                        .frame(width: 30, height: 30)
                        .background(Color.appElevatedSurface, in: RoundedRectangle(cornerRadius: AppRadius.md))
                        .overlay(
                            RoundedRectangle(cornerRadius: AppRadius.md)
                                .strokeBorder(Color.appControlBorder, lineWidth: 1)
                        )
                }
                .buttonStyle(AppAdaptiveButtonStyle())
                .help("Close (Esc)")
                .accessibilityLabel("Close Preview")
            }
            .padding(.horizontal, AppSpacing.xl)
            .padding(.vertical, AppSpacing.lg)

            Divider().background(Color.appBorder)

            OnlineLibraryInfoCards(item: item, showsActions: false)
                .id(item.id)

            Divider().background(Color.appBorder)

            actions
                .padding(.horizontal, AppSpacing.xl)
                .padding(.vertical, AppSpacing.lg)
        }
        .frame(width: detailsSidebarWidth)
        .frame(maxHeight: .infinity)
        .background(Color.appSidebarBackground)
        .overlay(alignment: .leading) {
            Divider().background(Color.appBorder)
        }
    }

    // MARK: Actions

    @ViewBuilder
    private var actions: some View {
        let plib = library.plibAvailability(for: [item])
        VStack(spacing: AppSpacing.md) {
            if let progress = library.progress {
                OnlineLibraryProgressRow(progress: progress) { library.cancelDownloads() }
            }

            if let saved = library.savedURL(for: item) {
                actionButton(icon: "folder", label: "Show in Explorer") {
                    library.closePage()
                    Task { await explorer.navigate(toDropped: saved) }
                }
                actionButton(icon: "magnifyingglass", label: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([saved])
                }
            } else {
                actionButton(icon: "arrow.down.circle", label: item.isVideo ? "Download Video" : "Download Image") {
                    library.download([item])
                }
                .disabled(library.isDownloading)
            }

            if !item.isVideo {
                actionButton(icon: "doc.zipper", label: library.isPlibSaved(item) ? ".plib Saved" : "Download .plib") {
                    library.downloadPlib([item])
                }
                .disabled(!plib.allowed || library.isPlibSaved(item) || library.isDownloading)
                .help(plib.reason ?? "The generation's images and reference images in one .plib")
            }

            if let prompt = item.generation.visiblePrompt {
                actionButton(icon: "doc.on.doc", label: "Copy Prompt") {
                    ClipboardService.copyString(prompt)
                    explorer.showToast("Prompt copied", type: .success)
                }
            }
        }
    }

    /// The browser lightbox's bottom action button.
    private func actionButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: AppSpacing.md) {
                Image(systemName: icon)
                    .font(.appBody)
                Text(label)
                    .font(.appIcon(13, weight: .medium))
            }
            .foregroundStyle(Color.appPrimaryText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color.appElevatedSurface)
            .cornerRadius(AppRadius.md)
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.md)
                    .strokeBorder(Color.appControlBorder, lineWidth: 1)
            )
        }
        .buttonStyle(AppAdaptiveButtonStyle())
    }
}
