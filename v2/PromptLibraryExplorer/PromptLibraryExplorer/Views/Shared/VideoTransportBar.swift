import AppKit
import AVKit
import Combine
import SwiftUI

// MARK: - Transport bar

/// The lightboxes' video controls: one floating capsule in the zoom bar's style
/// (overlay surface, hairline stroke). A simple player: a white round play /
/// pause button and loop, then the time, a scrubber, the duration, volume (a
/// vertical pop-up above its button, so the bar never grows), Picture in
/// Picture and full screen. Speed has no control in the bar: J / K / L shuttle
/// it and `VideoSpeedHUD` shows the new speed over the video, then fades.
/// Replaces AVKit's own floating controls, which the lightbox surface turns
/// off. Keys: Space play / pause, J / K / L shuttle, , / . step a frame.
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

    @State private var isVolumeOpen = false
    /// The pointer is on the bar / on the volume pop-up (it sits outside the bar).
    @State private var isHoveringBar = false
    @State private var isHoveringVolume = false
    @State private var volumeCloseTask: Task<Void, Never>?

    /// The player's last rate (J plays in reverse; looping wraps it at the start).
    @State private var rate: Float = 0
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
            playPauseButton

            barButton("repeat", label: loops ? "Stop Looping" : "Loop", help: loops ? "Stop Looping" : "Loop", isActive: loops) {
                loops.toggle()
            }
            .accessibilityValue(loops ? "On" : "Off")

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
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .padding(.vertical, 8)
        .background(Color.appOverlaySurface, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.appOverlayStroke, lineWidth: 1))
        .shadow(color: Color.appShadowColor, radius: 14, y: 6)
        // Leaving the bar (and the pop-up) folds the volume away again.
        .onHover { hovering in
            isHoveringBar = hovering
            scheduleVolumeClose()
        }
        .onAppear {
            startObserving()
            player.volume = Float(volume)
        }
        .onDisappear {
            stopObserving()
            volumeCloseTask?.cancel()
        }
        .onReceive(player.publisher(for: \.rate)) { newRate in
            let previous = rate
            rate = newRate
            // Reverse (J) stops at the start; looping wraps it round to the end.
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

    /// The white round play / pause button.
    private var playPauseButton: some View {
        Button {
            if isPlaying {
                player.pause()
            } else {
                player.playFromStartIfEnded()
            }
        } label: {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.appIcon(14, weight: .bold))
                .foregroundStyle(Color.black)
                // ▶ looks off-centre in a circle without a nudge.
                .offset(x: isPlaying ? 0 : 1)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.white))
                .contentShape(Circle())
        }
        .buttonStyle(AppAdaptiveButtonStyle())
        .help(isPlaying ? "Pause (Space or K)" : "Play (Space or L)")
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }

    /// The speaker; its level slider and mute open in a vertical pop-up above it.
    private var volumeControl: some View {
        let symbol = isMuted || volume <= 0 ? "speaker.slash.fill"
            : volume < 0.34 ? "speaker.wave.1.fill"
            : volume < 0.67 ? "speaker.wave.2.fill"
            : "speaker.wave.3.fill"
        return barButton(symbol, label: "Volume", help: isVolumeOpen ? "Hide Volume" : "Volume", isActive: isVolumeOpen) {
            volumeCloseTask?.cancel()
            withAnimation(.easeInOut(duration: 0.16)) { isVolumeOpen.toggle() }
        }
        .accessibilityValue(isMuted ? "Muted" : "\(Int((volume * 100).rounded()))%")
        .overlay(alignment: .bottom) {
            if isVolumeOpen {
                volumePopUp
                    // Lifted clear of the bar: from the 28 pt button's bottom,
                    // past the button, the rest of the bar (36 pt row, 8 pt
                    // padding) and an 8 pt gap. Offset moves the hit area too.
                    .fixedSize()
                    .offset(y: -Self.volumePopUpLift)
                    .transition(.opacity)
            }
        }
    }

    /// Button (28) + half the row's extra height ((36 - 28) / 2) + bar
    /// padding (8) + gap (8).
    private static let volumePopUpLift: CGFloat = 28 + 4 + 8 + 8

    private var volumePopUp: some View {
        VStack(spacing: 8) {
            // A rotated system slider draws blank and keeps its old hit area,
            // so the level is a small vertical slider of our own.
            VerticalLevelSlider(value: volume) { setVolume($0) }
                .frame(width: 28, height: 100)
            // Muted, the level still shows (what Unmute returns to), dimmed.
            .opacity(isMuted ? 0.45 : 1)

            barButton(
                isMuted ? "speaker.slash.fill" : "speaker.slash",
                label: isMuted ? "Unmute" : "Mute",
                help: isMuted ? "Unmute" : "Mute",
                isActive: isMuted
            ) {
                player.isMuted.toggle()
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 7)
        .frame(width: 42)
        .background(Color.appOverlaySurface, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.appOverlayStroke, lineWidth: 1))
        .shadow(color: Color.appShadowColor, radius: 10, y: 4)
        .onHover { hovering in
            isHoveringVolume = hovering
            scheduleVolumeClose()
        }
    }

    /// Folds the pop-up once the pointer has left both the bar and the pop-up
    /// (after a moment, so crossing the gap between them doesn't close it).
    private func scheduleVolumeClose() {
        volumeCloseTask?.cancel()
        guard isVolumeOpen, !isHoveringBar, !isHoveringVolume else { return }
        volumeCloseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, !isHoveringBar, !isHoveringVolume else { return }
            withAnimation(.easeInOut(duration: 0.16)) { isVolumeOpen = false }
        }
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


/// A vertical 0…1 level: a thin track, a white fill and knob; click or drag
/// anywhere along it. VoiceOver adjusts it in 10% steps.
private struct VerticalLevelSlider: View {
    let value: Double
    let onChange: (Double) -> Void

    private let knob: CGFloat = 12

    var body: some View {
        GeometryReader { geo in
            let usable = max(geo.size.height - knob, 1)
            let level = min(max(value, 0), 1)
            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(Color.white.opacity(0.2))
                    .frame(width: 4)
                    .padding(.vertical, knob / 2)
                Capsule()
                    .fill(Color.white)
                    .frame(width: 4, height: knob / 2 + usable * level)
                Circle()
                    .fill(Color.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .offset(y: -usable * level)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let fromBottom = geo.size.height - knob / 2 - drag.location.y
                        onChange(min(max(Double(fromBottom / usable), 0), 1))
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((value * 100).rounded()))%")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onChange(min(value + 0.1, 1))
            case .decrement: onChange(max(value - 0.1, 0))
            @unknown default: break
            }
        }
    }
}
