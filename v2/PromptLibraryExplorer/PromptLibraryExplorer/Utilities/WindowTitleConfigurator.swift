import AppKit
import SwiftUI

/// Configures the main browser window: no title text, a transparent title bar
/// so the window buttons sit on the v2 ground (the toolbar is hidden; its
/// controls are in the browser's section bar), and records the window for
/// `ModalKeyGuard`.
struct WindowTitleConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onUpdate = configure(window:)
        return view
    }

    func updateNSView(_ nsView: TrackingView, context: Context) {
        configure(window: nsView.window)
    }

    private func configure(window: NSWindow?) {
        guard let window else { return }
        ModalKeyGuard.mainBrowserWindow = window
        if !window.title.isEmpty { window.title = "" }
        if !window.subtitle.isEmpty { window.subtitle = "" }
        if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
    }

    /// Once per window: the title bar goes transparent over the ground colour
    /// (a dynamic colour, so it follows light / dark with the theme).
    fileprivate static func applyGround(to window: NSWindow) {
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(Color.appGround)
    }

    final class TrackingView: NSView {
        var onUpdate: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { WindowTitleConfigurator.applyGround(to: window) }
            onUpdate?(window)
        }

        override func layout() {
            super.layout()
            onUpdate?(window)
        }
    }
}
