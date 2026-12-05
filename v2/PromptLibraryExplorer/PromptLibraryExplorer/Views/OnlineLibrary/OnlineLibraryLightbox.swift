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
    @State private var isHoveringViewport = false
    @State private var audio = V2AudioPlayback()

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
        .background(Color.appGround)
        .compositingGroup()
        .task(id: item.id) { await load() }
        .onDisappear { player?.pause(); audio.stop() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Online preview, \(item.fileName)")
    }

    private func load() async {
        player?.pause()
        player = nil
        audio.stop()
        isLoading = true
        if item.isAudio {
            image = nil
            if let url = await library.playbackURL(for: item) { audio.load(url) }
            isLoading = false
            return
        }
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
            if item.isAudio {
                audioStage
            } else if let player {
                LightboxVideoSurface(player: player, onClick: {
                    if player.timeControlStatus == .paused { player.playFromStartIfEnded() } else { player.pause() }
                })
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

            // The browser lightbox's transport bar, shown while the pointer is over the media.
            if let player, !item.isAudio {
                VideoTransportBar(player: player, onFullScreen: { VideoFullScreen.present(player: player) })
                    // A new AVPlayer per item: a fresh bar observes it.
                    .id(ObjectIdentifier(player))
                    .padding(.horizontal, navArrowInset + navArrowSize + AppSpacing.md)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .opacity(isHoveringViewport ? 1 : 0)
                    .allowsHitTesting(isHoveringViewport)
                    .animation(.easeInOut(duration: 0.14), value: isHoveringViewport)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { isHoveringViewport = $0 }
        .clipped()
    }

    /// Audio has no picture: a large waveform with play / pause and the time.
    private var audioStage: some View {
        VStack(spacing: 24) {
            V2WaveformBars(seed: item.path, count: 64, height: 120, progress: audio.progress, barColor: .appDash)
            HStack(spacing: 14) {
                Button {
                    audio.toggle()
                } label: {
                    Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                        .font(.appIcon(18))
                        .foregroundStyle(Color.appChosenInk)
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(Color.appChosen))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(audio.isPlaying ? "Pause" : "Play")
                Text(V2AudioPlayback.clock(audio.current) + " / " + (audio.duration > 0 ? V2AudioPlayback.clock(audio.duration) : (item.generation.durationText ?? "–")))
                    .font(.appSans(14, .semibold).monospacedDigit())
                    .foregroundStyle(Color.appSecondaryText)
            }
            Text(item.trackName.map { "\($0) · \(item.generation.title)" } ?? item.generation.title)
                .font(.appSans(15, .bold))
                .foregroundStyle(Color.appPrimaryText)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .frame(maxWidth: 520)
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                actionButton(icon: "arrow.down.circle", label: item.isAudio ? "Save Audio" : item.isVideo ? "Save Video" : "Save Image") {
                    library.download([item])
                }
                .disabled(library.isDownloading)
            }

            if item.isImage {
                actionButton(icon: "doc.zipper", label: library.isPlibSaved(item) ? ".plib Saved" : "Save .plib") {
                    library.downloadPlib([item])
                }
                .disabled(!plib.allowed || library.isPlibSaved(item) || library.isDownloading)
                .help(plib.reason ?? "The generation's images and reference images in one .plib")
            }

            if let prompt = item.generation.visiblePrompt {
                actionButton(icon: "doc.on.doc", label: item.isAudio ? "Copy Text" : "Copy Prompt") {
                    ClipboardService.copyString(prompt)
                    explorer.showToast(item.isAudio ? "Text copied" : "Prompt copied", type: .success)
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
