import AppKit
import AVKit
import SwiftUI

/// Plays the lightbox's video across the whole screen: a borderless black
/// window over the browser's screen (Dock and menu bar hidden), sharing the
/// lightbox's AVPlayer, so the clip carries on where it was and returns to the
/// lightbox at the same spot. The transport bar floats at the bottom; once the
/// pointer stops moving it fades, with the pointer, after a few seconds
/// (playing or not; not while the pointer rests on the bar). Keys (handled by
/// the window, before any view): Space play / pause, ← / → five seconds,
/// J K L shuttle (the new speed shows over the picture, then fades), , . a
/// frame, F or Esc to leave.
/// A click plays / pauses, a double-click leaves.
@MainActor
final class VideoFullScreen {
    private static var current: VideoFullScreen?
    static var isPresented: Bool { current != nil }

    static func present(player: AVPlayer) {
        guard current == nil else { return }
        let screen = ModalKeyGuard.mainBrowserWindow?.screen ?? NSScreen.main
        let presentation = VideoFullScreen(player: player, screen: screen)
        current = presentation
        presentation.show()
    }

    static func dismiss() {
        current?.close()
    }

    private let model: VideoFullScreenModel
    private var window: VideoFullScreenWindow?
    private let playerView = PlayerLayerView()
    private var savedPresentationOptions: NSApplication.PresentationOptions = []

    private init(player: AVPlayer, screen: NSScreen?) {
        model = VideoFullScreenModel(player: player)
        let frame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        let window = VideoFullScreenWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.hasShadow = false
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
        window.title = "Video"
        window.setFrame(frame, display: false)

        let container = SlideshowContainerView(frame: CGRect(origin: .zero, size: frame.size))
        playerView.frame = container.bounds
        playerView.autoresizingMask = [.width, .height]
        playerView.playerLayer.backgroundColor = NSColor.black.cgColor
        playerView.playerLayer.player = player
        container.addSubview(playerView)

        let hosting = NSHostingView(rootView: VideoFullScreenView(model: model))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        container.onMouseMoved = { [weak model] in model?.pointerMoved() }

        window.contentView = container
        window.onKey = { [weak model] key in model?.perform(key) }
        window.onOtherKey = { [weak model] event in
            guard let model, model.player.handleTransportKey(event) else { return false }
            model.pointerMoved()
            return true
        }
        window.onCloseRequest = { VideoFullScreen.dismiss() }
        self.window = window
        model.onClose = { VideoFullScreen.dismiss() }
    }

    private func show() {
        guard let window else { return }
        savedPresentationOptions = NSApp.presentationOptions
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window.contentView)
        NSApp.activate(ignoringOtherApps: true)
        model.pointerMoved()
    }

    private func close() {
        guard VideoFullScreen.current === self else { return }
        VideoFullScreen.current = nil
        model.stop()
        // Detach only: the lightbox keeps the player (and its place in the clip).
        playerView.playerLayer.player = nil
        NSApp.presentationOptions = savedPresentationOptions
        NSCursor.setHiddenUntilMouseMoves(false)
        window?.orderOut(nil)
        window?.close()
        window = nil
        ModalKeyGuard.mainBrowserWindow?.makeKeyAndOrderFront(nil)
    }
}

enum VideoFullScreenKey {
    case playPause, back, forward, exit
}

@MainActor
@Observable
final class VideoFullScreenModel {
    let player: AVPlayer
    var controlsVisible = true
    var isHoveringControls = false {
        didSet { if isHoveringControls { controlsVisible = true } else { scheduleHide() } }
    }
    @ObservationIgnored var onClose: (() -> Void)?
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    init(player: AVPlayer) {
        self.player = player
    }

    func pointerMoved() {
        controlsVisible = true
        scheduleHide()
    }

    func perform(_ key: VideoFullScreenKey) {
        switch key {
        case .playPause: togglePlayback()
        case .back: skip(by: -5)
        case .forward: skip(by: 5)
        case .exit: onClose?()
        }
    }

    func togglePlayback() {
        if player.timeControlStatus == .paused {
            player.playFromStartIfEnded()
        } else {
            player.pause()
        }
        pointerMoved()
    }

    func stop() {
        hideTask?.cancel()
        hideTask = nil
    }

    private func skip(by seconds: Double) {
        let now = player.currentTime().seconds
        guard now.isFinite else { return }
        var target = max(now + seconds, 0)
        if let end = player.currentItem?.duration.seconds, end.isFinite, end > 0 { target = min(target, end) }
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        pointerMoved()
    }

    /// Controls (and the pointer) fade after 2.5 s of a still pointer.
    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let self else { return }
            guard !self.isHoveringControls else { return }
            self.controlsVisible = false
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }
}

private struct VideoFullScreenView: View {
    @Bindable var model: VideoFullScreenModel

    var body: some View {
        ZStack(alignment: .bottom) {
            // The picture is the AppKit layer underneath; this takes the clicks.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { model.perform(.exit) }
                .onTapGesture { model.togglePlayback() }

            // J / L speed changes: "2×" in the middle of the screen, then it fades.
            VideoSpeedHUD(player: model.player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            VideoTransportBar(player: model.player, isFullScreen: true, onFullScreen: { model.perform(.exit) })
                .onHover { model.isHoveringControls = $0 }
                .padding(.bottom, 48)
                .opacity(model.controlsVisible ? 1 : 0)
                .allowsHitTesting(model.controlsVisible)
                .animation(.easeInOut(duration: 0.2), value: model.controlsVisible)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Full Screen Video")
    }
}

final class VideoFullScreenWindow: NSWindow {
    var onKey: ((VideoFullScreenKey) -> Void)?
    /// Keys beyond the window's own (the transport's J K L , .); true = handled.
    var onOtherKey: ((NSEvent) -> Bool)?
    var onCloseRequest: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if modifiers.isEmpty, let key = Self.key(for: event.keyCode) {
                // Held arrows keep skipping; the rest act once per press.
                if !event.isARepeat || key == .back || key == .forward { onKey?(key) }
                return
            }
            if onOtherKey?(event) == true { return }
        }
        super.sendEvent(event)
    }

    private static func key(for keyCode: UInt16) -> VideoFullScreenKey? {
        switch keyCode {
        case KeyCode.space.rawValue: return .playPause
        case KeyCode.leftArrow.rawValue: return .back
        case KeyCode.rightArrow.rawValue: return .forward
        case KeyCode.escape.rawValue, KeyCode.f.rawValue: return .exit
        default: return nil
        }
    }

    /// File ▸ Close (⌘W) leaves full screen (a borderless window has no close button).
    override func performClose(_ sender: Any?) {
        onCloseRequest?()
    }

    override func cancelOperation(_ sender: Any?) {
        onCloseRequest?()
    }
}
