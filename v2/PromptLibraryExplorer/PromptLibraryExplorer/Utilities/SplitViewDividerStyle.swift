import AppKit
import SwiftUI

/// Styles the main window's NSSplitView (NavigationSplitView) dividers: thin,
/// and, as in the design, a hover hint that a panel can be resized: a faded
/// line with a small pill grip in the middle, hidden until the pointer is over
/// the divider (and while it's dragged).
struct SplitViewDividerStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onAppear {
                // After a short delay (to let the window assemble), style all NSSplitViews
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    styleSplitViews()
                }
            }
    }

    private func styleSplitViews() {
        for window in NSApplication.shared.windows {
            findAndStyleSplitViews(in: window.contentView)
        }
    }

    private func findAndStyleSplitViews(in view: NSView?) {
        guard let view else { return }
        if let splitView = view as? NSSplitView {
            splitView.dividerStyle = .thin
            SplitDividerHints.install(on: splitView)
        }
        for subview in view.subviews {
            findAndStyleSplitViews(in: subview)
        }
    }
}

extension View {
    func styledSplitViewDividers() -> some View {
        modifier(SplitViewDividerStyle())
    }
}

// MARK: - Resize hints

/// Keeps one `SplitDividerHintView` over each divider of a split view, moving
/// them whenever the split view lays out its panes.
@MainActor
final class SplitDividerHints {
    private static var installed: [ObjectIdentifier: SplitDividerHints] = [:]

    private weak var splitView: NSSplitView?
    private var hints: [SplitDividerHintView] = []
    private var observers: [NSObjectProtocol] = []

    static func install(on splitView: NSSplitView) {
        let key = ObjectIdentifier(splitView)
        if let existing = installed[key], existing.splitView === splitView {
            existing.layout()
            return
        }
        let hints = SplitDividerHints(splitView: splitView)
        installed[key] = hints
        hints.layout()
    }

    private init(splitView: NSSplitView) {
        self.splitView = splitView
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSSplitView.didResizeSubviewsNotification, object: splitView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        })
        splitView.postsFrameChangedNotifications = true
        observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: splitView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        })
    }

    /// One hint per divider between two visible panes. The hints live in the
    /// split view's superview, just above it: NSSplitView turns every subview
    /// into a pane (`arrangesAllSubviews`), so they can't go inside it.
    private func layout() {
        guard let splitView, let host = splitView.superview else { return }
        let panes = splitView.arrangedSubviews.filter { !($0 is SplitDividerHintView) }
        var frames: [CGRect] = []
        if panes.count > 1 {
            for index in 0..<(panes.count - 1) {
                let leading = panes[index]
                let trailing = panes[index + 1]
                // A collapsed pane (the hidden sidebar) has no divider to drag.
                guard !leading.isHidden, !trailing.isHidden,
                      leading.frame.width >= 1, trailing.frame.width >= 1 else { continue }
                let x = (leading.frame.maxX + trailing.frame.minX) / 2
                let local = CGRect(
                    x: x - SplitDividerHintView.width / 2,
                    y: 0,
                    width: SplitDividerHintView.width,
                    height: splitView.bounds.height
                )
                frames.append(splitView.convert(local, to: host))
            }
        }
        while hints.count < frames.count {
            hints.append(SplitDividerHintView(frame: .zero))
        }
        while hints.count > frames.count {
            hints.removeLast().removeFromSuperview()
        }
        for (hint, frame) in zip(hints, frames) {
            hint.frame = frame
            if hint.superview !== host {
                hint.removeFromSuperview()
                host.addSubview(hint, positioned: .above, relativeTo: splitView)
            }
        }
    }
}

/// The hint itself: takes no clicks (the divider underneath still drags), but
/// tracks the pointer to fade the line and grip in and out.
final class SplitDividerHintView: NSView {
    static let width: CGFloat = 12
    /// Kept clear of the panels' rounded corners, as in the design.
    private static let verticalInset: CGFloat = 8

    private let line = CALayer()
    private let grip = CALayer()
    private var isHovering = false {
        didSet { if isHovering != oldValue { updateVisibility() } }
    }
    private var isDragging = false {
        didSet { if isDragging != oldValue { updateVisibility() } }
    }
    private var dragMonitor: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(line)
        layer?.addSublayer(grip)
        layer?.opacity = 0
        grip.cornerRadius = 2
        updateColours()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
    }

    override var isFlipped: Bool { true }

    /// Clicks and drags fall through to the split view's divider.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let top = Self.verticalInset
        let height = max(0, bounds.height - Self.verticalInset * 2)
        line.frame = CGRect(x: (bounds.width - 1) / 2, y: top, width: 1, height: height)
        grip.frame = CGRect(x: (bounds.width - 4) / 2, y: top + (height - 28) / 2, width: 4, height: 28)
        CATransaction.commit()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        watchForDrag()
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
    }

    /// The divider takes the mouse-down, so watch for a drag that starts here
    /// to keep the hint up while the panel is resized.
    private func watchForDrag() {
        guard dragMonitor == nil else { return }
        dragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .mouseMoved]) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .leftMouseDown:
                if self.isHovering { self.isDragging = true }
            case .leftMouseUp:
                self.isDragging = false
                self.stopWatchingIfIdle()
            default:
                self.stopWatchingIfIdle()
            }
            return event
        }
    }

    private func stopWatchingIfIdle() {
        guard !isHovering, !isDragging, let monitor = dragMonitor else { return }
        NSEvent.removeMonitor(monitor)
        dragMonitor = nil
    }

    private func updateVisibility() {
        let visible = isHovering || isDragging
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = layer?.presentation()?.opacity ?? layer?.opacity
        animation.toValue = visible ? 1 : 0
        animation.duration = 0.15
        layer?.add(animation, forKey: "fade")
        layer?.opacity = visible ? 1 : 0
        if !visible { stopWatchingIfIdle() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColours()
    }

    /// White on dark (the design), the text colour on light.
    private func updateColours() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let ink = NSColor(Color.appPrimaryText)
            line.backgroundColor = ink.withAlphaComponent(0.22).cgColor
            grip.backgroundColor = ink.withAlphaComponent(0.75).cgColor
        }
    }
}
