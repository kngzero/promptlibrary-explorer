import AppKit
import AVKit
import Combine
import SwiftUI

// MARK: - Transport bar

/// The lightboxes' video controls: one floating capsule in the zoom bar's style
/// (overlay surface, hairline stroke, 28pt round buttons). An editor's
/// transport (go to start, play reverse, stop, play, go to end, loop), where
/// speed is the transport's job: pressing ▶ or ◀ again while it plays doubles
/// the speed, ⌥-click halves it (slow motion); then the time, a scrubber, the
/// duration, volume (click to open its slider and mute), Picture in Picture
/// and full screen. Replaces AVKit's own floating controls, which the
/// lightbox surface turns off. Keys: J / K / L shuttle, , / . step a frame.
struct VideoTransportBar: View {
    let player: AVPlayer
    /// Drives the PiP button; nil hides it (the Online Library has no PiP).
    var pictureInPicture: VideoPictureInPicture?
    /// Shown as Exit Full Screen inside `VideoFullScreen`.
    var isFullScreen = false
    /// Enters (or, full screen, leaves) full screen; nil hides the button.
    var onFullScreen: (() -> Void)?

    /// Loop and volume are viewing preferences, kept between videos and launches.
    @AppStorage("lightbox.video.loops") private var loops = false
    @AppStorage("lightbox.video.volume") private var volume = 1.0

    /// The player's rate: > 0 forward, < 0 reverse, 0 stopped.
    @State private var rate: Float = 0
    @State private var isVolumeOpen = false

    @State private var isPlaying = false
    @State private var isMuted = false
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var timeObserver: Any?
    /// While the scrubber is held: the time it shows, and whether to resume after.
    @State private var scrubTime: Double?
    @State private var resumeRate: Float = 0
    @State private var seeker = VideoSeekChaser()

    private var shownTime: Double { scrubTime ?? currentTime }

    var body: some View {
        HStack(spacing: 10) {
            transport

            divider

            timeLabel(shownTime)

            Slider(
                value: Binding(
                    get: { min(shownTime, max(duration, 0.01)) },
                    set: { scrub(to: $0) }
                ),
                in: 0...max(duration, 0.01),
                onEditingChanged: scrubbing
            )
            .controlSize(.small)
            .tint(Color.appPrimaryText)
            .frame(minWidth: 120, idealWidth: 260, maxWidth: 260)
            .disabled(duration <= 0)
            .accessibilityLabel("Playback Position")
            .accessibilityValue("\(MediaTimeMath.displayTimecode(shownTime, showsTenths: false)) of \(MediaTimeMath.displayTimecode(duration, showsTenths: false))")

            timeLabel(duration)

            divider

            volumeControl

            if let pictureInPicture, pictureInPicture.isSupported {
                barButton(
                    pictureInPicture.isActive ? "pip.exit" : "pip.enter",
                    label: pictureInPicture.isActive ? "Exit Picture in Picture" : "Picture in Picture",
                    help: pictureInPicture.isActive ? "Exit Picture in Picture" : "Picture in Picture",
                    isActive: pictureInPicture.isActive
                ) {
                    pictureInPicture.toggle()
                }
                .disabled(!pictureInPicture.isPossible && !pictureInPicture.isActive)
            }

            if let onFullScreen {
                barButton(
                    isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                    label: isFullScreen ? "Exit Full Screen" : "Play Full Screen",
                    help: isFullScreen ? "Exit Full Screen (F or Esc)" : "Play Full Screen (F)",
                    action: onFullScreen
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.appOverlaySurface, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.appOverlayStroke, lineWidth: 1))
        .shadow(color: Color.appShadowColor, radius: 14, y: 6)
        // Leaving the bar folds the volume slider away again.
        .onHover { hovering in
            if !hovering, isVolumeOpen {
                withAnimation(.easeInOut(duration: 0.16)) { isVolumeOpen = false }
            }
        }
        .onAppear {
            startObserving()
            player.volume = Float(volume)
        }
        .onDisappear { stopObserving() }
        .onReceive(player.publisher(for: \.rate)) { newRate in
            let previous = rate
            rate = newRate
            // Reverse stops at the start; looping wraps it round to the end.
            if loops, newRate == 0, previous < 0, duration > 0, player.currentTime().seconds <= 0.1 {
                player.seek(to: CMTime(seconds: duration, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                    Task { @MainActor in player.rate = previous }
                }
            }
        }
        .onReceive(player.publisher(for: \.timeControlStatus)) { status in
            isPlaying = status != .paused
        }
        .onReceive(player.publisher(for: \.isMuted)) { isMuted = $0 }
        // AVPlayer isn't observable by SwiftUI: KVO the item to reset the clock.
        .onReceive(player.publisher(for: \.currentItem)) { item in
            currentTime = 0
            scrubTime = nil
            duration = 0
            loadDuration(of: item)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
            guard loops, let item = note.object as? AVPlayerItem, item === player.currentItem else { return }
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Video Controls")
    }

    // MARK: Pieces

    /// |◀◀  ◀  ■  ▶  ▶▶|  ⟲, and the shuttle speed while it isn't 1×.
    private var transport: some View {
        let forward = rate > 0
        let reverse = rate < 0
        let canReverse = player.currentItem?.canPlayReverse ?? false
        return HStack(spacing: 2) {
            barButton("backward.end.alt.fill", label: "Go to Start", help: "Go to Start") {
                player.goToStart()
            }
            Button {
                player.shuttle(forward: false, slower: NSEvent.modifierFlags.contains(.option))
            } label: {
                // There is no reverse play symbol: mirror ▶.
                transportGlyph("play.fill", isActive: reverse, mirrored: true)
            }
            .buttonStyle(AppAdaptiveButtonStyle())
            .disabled(!canReverse)
            .help(canReverse ? "Play Reverse (J) · again: faster · ⌥-click: slower" : "This clip can't play in reverse")
            .accessibilityLabel("Play Reverse")

            barButton("stop.fill", label: "Stop", help: "Stop (K)") {
                player.pause()
            }

            Button {
                player.shuttle(forward: true, slower: NSEvent.modifierFlags.contains(.option))
            } label: {
                transportGlyph("play.fill", isActive: forward, mirrored: false)
            }
            .buttonStyle(AppAdaptiveButtonStyle())
            .help("Play (L or Space) · again: faster · ⌥-click: slower")
            .accessibilityLabel("Play")

            barButton("forward.end.alt.fill", label: "Go to End", help: "Go to End") {
                player.goToEnd()
            }

            barButton("repeat", label: loops ? "Stop Looping" : "Loop", help: loops ? "Stop Looping" : "Loop", isActive: loops) {
                loops.toggle()
            }
            .accessibilityValue(loops ? "On" : "Off")

            if rate != 0, rate != 1 {
                Text(Self.speedLabel(rate))
                    .font(.appCalloutEmphasis.monospacedDigit())
                    .foregroundStyle(Color.appPrimaryText)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 22)
                    .background(Capsule().fill(Color.appOverlayActiveFill))
                    .padding(.leading, 4)
                    .transition(.opacity)
                    .accessibilityLabel("Speed \(Self.speedLabel(rate))")
            }
        }
        .animation(.easeInOut(duration: 0.12), value: rate)
    }

    private func transportGlyph(_ symbol: String, isActive: Bool, mirrored: Bool) -> some View {
        Image(systemName: symbol)
            .font(.appHeadline)
            .scaleEffect(x: mirrored ? -1 : 1, y: 1)
            .foregroundStyle(Color.appPrimaryText)
            .frame(width: 28, height: 28)
            .background(Circle().fill(isActive ? Color.appOverlayActiveFill : Color.clear))
            .contentShape(Circle())
    }

    /// The speaker opens the volume slider and a mute button beside it.
    private var volumeControl: some View {
        let symbol = isMuted || volume <= 0 ? "speaker.slash.fill"
            : volume < 0.34 ? "speaker.wave.1.fill"
            : volume < 0.67 ? "speaker.wave.2.fill"
            : "speaker.wave.3.fill"
        return HStack(spacing: 4) {
            barButton(symbol, label: "Volume", help: isVolumeOpen ? "Hide Volume" : "Volume", isActive: isVolumeOpen) {
                withAnimation(.easeInOut(duration: 0.16)) { isVolumeOpen.toggle() }
            }
            .accessibilityValue(isMuted ? "Muted" : "\(Int((volume * 100).rounded()))%")

            if isVolumeOpen {
                HStack(spacing: 4) {
                    Slider(
                        value: Binding(get: { volume }, set: { setVolume($0) }),
                        in: 0...1
                    )
                    .controlSize(.small)
                    .tint(Color.appPrimaryText)
                    .frame(width: 84)
                    // Muted, the level still shows (what Unmute returns to), dimmed.
                    .opacity(isMuted ? 0.45 : 1)
                    .accessibilityLabel("Volume")
                    .accessibilityValue("\(Int((volume * 100).rounded()))%")

                    barButton(
                        isMuted ? "speaker.slash.fill" : "speaker.slash",
                        label: isMuted ? "Unmute" : "Mute",
                        help: isMuted ? "Unmute" : "Mute",
                        isActive: isMuted
                    ) {
                        player.isMuted.toggle()
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .leading)))
            }
        }
    }

    /// "2×", "½×" style labels; reverse reads "−2×".
    static func speedLabel(_ rate: Float) -> String {
        let magnitude = abs(rate)
        let text = magnitude == magnitude.rounded() ? String(Int(magnitude)) : String(format: "%g", magnitude)
        return (rate < 0 ? "−" : "") + text + "×"
    }

    /// Dragging the level unmutes.
    private func setVolume(_ value: Double) {
        volume = min(max(value, 0), 1)
        player.volume = Float(volume)
        if player.isMuted { player.isMuted = false }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.appOverlayDivider)
            .frame(width: 1, height: 18)
            .accessibilityHidden(true)
    }

    private func timeLabel(_ seconds: Double) -> some View {
        Text(MediaTimeMath.displayTimecode(seconds, showsTenths: false))
            .font(.appCalloutEmphasis.monospacedDigit())
            .foregroundStyle(Color.appPrimaryText)
            .frame(minWidth: 36)
            .accessibilityHidden(true)
    }

    private func barButton(_ symbol: String, label: String, help: String, isActive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.appHeadline)
                .foregroundStyle(Color.appPrimaryText)
                .frame(width: 28, height: 28)
                .background(Circle().fill(isActive ? Color.appOverlayActiveFill : Color.clear))
                .contentShape(Circle())
        }
        .buttonStyle(AppAdaptiveButtonStyle())
        .help(help)
        .accessibilityLabel(label)
    }

    // MARK: Playback

    private func scrubbing(_ isEditing: Bool) {
        if isEditing {
            resumeRate = player.rate
            player.pause()
            scrubTime = currentTime
        } else {
            let target = scrubTime ?? currentTime
            // Land exactly where the scrubber stopped.
            seeker.seek(player, to: target, exact: true) {
                // Carry on at the speed and direction it had.
                if resumeRate != 0 { player.rate = resumeRate }
                resumeRate = 0
            }
            currentTime = target
            scrubTime = nil
        }
    }

    private func scrub(to seconds: Double) {
        if scrubTime == nil {
            // A click on the track without a drag.
            currentTime = seconds
            seeker.seek(player, to: seconds, exact: true)
            return
        }
        scrubTime = seconds
        seeker.seek(player, to: seconds, exact: false)
    }

    private func startObserving() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { time in
            MainActor.assumeIsolated {
                let seconds = time.seconds
                if scrubTime == nil, !seeker.isSeeking, seconds.isFinite {
                    currentTime = max(seconds, 0)
                }
                // Fallback while the async duration load is still out.
                if duration <= 0, let itemDuration = player.currentItem?.duration.seconds, itemDuration.isFinite, itemDuration > 0 {
                    duration = itemDuration
                }
            }
        }
    }

    private func stopObserving() {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
    }

    private func loadDuration(of item: AVPlayerItem?) {
        guard let item else { return }
        Task {
            guard let value = try? await item.asset.load(.duration), value.seconds.isFinite, value.seconds > 0 else { return }
            await MainActor.run {
                // A late answer for an item that has since been replaced is dropped.
                if player.currentItem === item { duration = value.seconds }
            }
        }
    }
}

/// Coalesces scrubber seeks: one seek in flight, and only the latest target
/// runs after it (Apple's "chase time" pattern), so dragging stays smooth.
@MainActor
final class VideoSeekChaser {
    private(set) var isSeeking = false
    private var pending: (seconds: Double, exact: Bool, completion: (() -> Void)?)?

    func seek(_ player: AVPlayer, to seconds: Double, exact: Bool, completion: (() -> Void)? = nil) {
        pending = (seconds, exact, completion)
        guard !isSeeking else { return }
        runNext(player)
    }

    private func runNext(_ player: AVPlayer) {
        guard let next = pending else {
            isSeeking = false
            return
        }
        pending = nil
        isSeeking = true
        let time = CMTime(seconds: next.seconds, preferredTimescale: 600)
        let tolerance: CMTime = next.exact ? .zero : CMTime(value: 1, timescale: 10)
        player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in
                next.completion?()
                self?.runNext(player)
            }
        }
    }
}

extension AVPlayer {
    /// Play, starting over when the clip has run to its end (play() alone
    /// would sit on the last frame).
    func playFromStartIfEnded() {
        if let item = currentItem {
            let now = item.currentTime().seconds
            let end = item.duration.seconds
            if now.isFinite, end.isFinite, end > 0, now >= end - 0.05 {
                seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
        play()
    }

    func goToStart() {
        seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func goToEnd() {
        pause()
        guard let item = currentItem, item.duration.seconds.isFinite else { return }
        seek(to: item.duration, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stepFrame(by count: Int) {
        pause()
        currentItem?.step(byCount: count)
    }

    /// The transport's speed control. ▶ / ◀ from a stop (or the other
    /// direction) plays at 1×; again in the same direction doubles, `slower`
    /// (⌥) halves instead, within what the clip can do (fast forward to 8×,
    /// reverse to 8× only when the clip allows it, slow motion to ¼×). Playing
    /// from the very end (or reversing from the very start) wraps round first.
    func shuttle(forward: Bool, slower: Bool) {
        guard let item = currentItem else { return }
        if !forward, !item.canPlayReverse { return }
        let current = rate
        let sameDirection = forward ? current > 0 : current < 0
        var magnitude: Float = sameDirection
            ? (slower ? abs(current) / 2 : abs(current) * 2)
            : (slower ? 0.5 : 1)
        let fastest: Float = forward ? (item.canPlayFastForward ? 8 : 2) : (item.canPlayFastReverse ? 8 : 1)
        let slowest: Float = forward ? (item.canPlaySlowForward ? 0.25 : 1) : (item.canPlaySlowReverse ? 0.25 : 1)
        magnitude = min(max(magnitude, slowest), fastest)

        if !sameDirection {
            let now = item.currentTime().seconds
            let end = item.duration.seconds
            if now.isFinite, end.isFinite, end > 0 {
                if forward, now >= end - 0.05 { goToStart() }
                if !forward, now <= 0.05 { seek(to: item.duration, toleranceBefore: .zero, toleranceAfter: .zero) }
            }
        }
        rate = forward ? magnitude : -magnitude
    }

    /// Editor keys for a video on screen: J reverse, K stop, L play (J / L
    /// again for faster, ⌥ for slower), , and . one frame. True when handled.
    func handleTransportKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .shift])
        guard modifiers.isEmpty, currentItem != nil else { return false }
        let slower = event.modifierFlags.contains(.option)
        switch event.charactersIgnoringModifiers?.lowercased() ?? "" {
        case "j": if !event.isARepeat { shuttle(forward: false, slower: slower) }
        case "k": pause()
        case "l": if !event.isARepeat { shuttle(forward: true, slower: slower) }
        case ",", "<": stepFrame(by: -1)
        case ".", ">": stepFrame(by: 1)
        default: return false
        }
        return true
    }
}

// MARK: - Picture in Picture

/// Connects the transport bar's PiP button to the lightbox surface's
/// AVPictureInPictureController.
@MainActor
@Observable
final class VideoPictureInPicture {
    let isSupported = AVPictureInPictureController.isPictureInPictureSupported()
    fileprivate(set) var isPossible = false
    fileprivate(set) var isActive = false
    @ObservationIgnored fileprivate weak var controller: AVPictureInPictureController?

    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else {
            controller.startPictureInPicture()
        }
    }
}

// MARK: - Lightbox surface

/// The lightbox's video picture: a bare AVPlayerLayer (no AVKit controls; the
/// transport bar is the controls). A click toggles playback. Picture in Picture
/// runs through `VideoPictureInPicture`; a clip still in PiP when the lightbox
/// closes keeps playing until PiP is closed.
struct LightboxVideoSurface: NSViewRepresentable {
    let player: AVPlayer
    var pictureInPicture: VideoPictureInPicture?
    var isPictureInPictureActive: Binding<Bool>?
    var onClick: (() -> Void)?

    func makeNSView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        configure(view)
        return view
    }

    func updateNSView(_ nsView: PlayerLayerView, context: Context) {
        configure(nsView)
    }

    static func dismantleNSView(_ nsView: PlayerLayerView, coordinator: ()) {
        nsView.prepareForRemoval()
    }

    private func configure(_ view: PlayerLayerView) {
        view.onClick = onClick
        view.onPictureInPictureActiveChange = { active in
            isPictureInPictureActive?.wrappedValue = active
        }
        guard !view.isRetainedForPictureInPicture else { return }
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
        view.attach(pictureInPicture)
    }
}

final class PlayerLayerView: NSView, AVPictureInPictureControllerDelegate {
    let playerLayer = AVPlayerLayer()
    var onClick: (() -> Void)?
    var onPictureInPictureActiveChange: ((Bool) -> Void)?
    private(set) var isRetainedForPictureInPicture = false

    private var pipController: AVPictureInPictureController?
    private weak var pipModel: VideoPictureInPicture?
    private var possibleObservation: NSKeyValueObservation?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        playerLayer.videoGravity = .resizeAspect
        layer = playerLayer
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func makeBackingLayer() -> CALayer { playerLayer }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1 { onClick?() } else { super.mouseDown(with: event) }
    }

    override var acceptsFirstResponder: Bool { false }

    /// Hooks the PiP controller to the bar's model (once; nil means no PiP).
    func attach(_ model: VideoPictureInPicture?) {
        guard let model, model.isSupported else { return }
        if pipController == nil, let controller = AVPictureInPictureController(playerLayer: playerLayer) {
            controller.delegate = self
            pipController = controller
            possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
                let possible = controller.isPictureInPicturePossible
                DispatchQueue.main.async { self?.pipModel?.isPossible = possible }
            }
        }
        if pipModel !== model {
            pipModel = model
            model.controller = pipController
            model.isPossible = pipController?.isPictureInPicturePossible ?? false
            model.isActive = pipController?.isPictureInPictureActive ?? false
        }
    }

    func prepareForRemoval() {
        if pipController?.isPictureInPictureActive == true {
            isRetainedForPictureInPicture = true
            PlayerLayerViewRetainer.shared.retain(self)
            onPictureInPictureActiveChange = nil
            onClick = nil
            return
        }
        tearDown()
    }

    private func tearDown() {
        playerLayer.player?.pause()
        playerLayer.player = nil
        possibleObservation = nil
        pipController?.delegate = nil
        pipController = nil
        onPictureInPictureActiveChange?(false)
        onPictureInPictureActiveChange = nil
        onClick = nil
    }

    private func setActive(_ active: Bool) {
        pipModel?.isActive = active
        onPictureInPictureActiveChange?(active)
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        setActive(true)
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        setActive(true)
    }

    func pictureInPictureControllerWillStopPictureInPicture(_ controller: AVPictureInPictureController) {
        setActive(false)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        setActive(false)
        if isRetainedForPictureInPicture {
            isRetainedForPictureInPicture = false
            PlayerLayerViewRetainer.shared.release(self)
            tearDown()
        }
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }
}

/// Keeps a lightbox video surface alive while its clip plays in PiP after the
/// lightbox has closed.
private final class PlayerLayerViewRetainer {
    static let shared = PlayerLayerViewRetainer()
    private var views: [ObjectIdentifier: PlayerLayerView] = [:]
    private init() {}

    func retain(_ view: PlayerLayerView) { views[ObjectIdentifier(view)] = view }
    func release(_ view: PlayerLayerView) { views.removeValue(forKey: ObjectIdentifier(view)) }
}
