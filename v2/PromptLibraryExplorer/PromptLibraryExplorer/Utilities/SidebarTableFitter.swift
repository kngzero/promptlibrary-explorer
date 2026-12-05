import AppKit
import os
import SwiftUI

/// Keeps the sidebar List's one table column as wide as the sidebar.
///
/// SwiftUI draws the sidebar `List` with an NSOutlineView whose single column
/// should track the scroll view's width. It can get stuck narrow (seen at
/// ~55 pt in a 245 pt sidebar: every label truncated to nothing, the scroller
/// still at the real edge). A probe in the sidebar's section headers finds the
/// table once; from then on every change to the visible width resizes the
/// column to fit, and each correction is logged (subsystem = bundle id,
/// category "sidebar") so the trigger can be traced.
struct SidebarTableWidthProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> ProbeView { ProbeView() }
    func updateNSView(_ nsView: ProbeView, context: Context) {}

    final class ProbeView: NSView {
        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            // The row is in the table only after this pass.
            DispatchQueue.main.async { [weak self] in self?.attach() }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func attach() {
            var view = superview
            while let current = view, !(current is NSTableView) { view = current.superview }
            if let table = view as? NSTableView { SidebarTableFitter.shared.track(table) }
        }
    }
}

@MainActor
final class SidebarTableFitter {
    static let shared = SidebarTableFitter()
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "PromptLibraryExplorer", category: "sidebar")

    private weak var table: NSTableView?
    private var observers: [NSObjectProtocol] = []

    func track(_ table: NSTableView) {
        guard table !== self.table else {
            fit()
            return
        }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        self.table = table
        var watched: [NSView] = [table]
        if let clip = table.enclosingScrollView?.contentView { watched.append(clip) }
        if let scroll = table.enclosingScrollView { watched.append(scroll) }
        for view in watched {
            view.postsFrameChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: view, queue: .main
            ) { _ in
                MainActor.assumeIsolated { SidebarTableFitter.shared.fit() }
            })
        }
        fit()
    }

    func fit() {
        guard let table, let column = table.tableColumns.last, table.tableColumns.count == 1 else { return }
        let visible = table.enclosingScrollView?.contentView.bounds.width ?? table.bounds.width
        // Only a clearly stuck column is touched (a collapsed or animating
        // sidebar is briefly tiny: leave that be).
        guard visible > 80, column.width < visible - 20 else { return }
        let before = column.width
        if column.maxWidth < visible { column.maxWidth = .greatestFiniteMagnitude }
        table.sizeLastColumnToFit()
        Self.log.notice("sidebar column was \(before, format: .fixed(precision: 0)) pt in a \(visible, format: .fixed(precision: 0)) pt sidebar; now \(column.width, format: .fixed(precision: 0)) pt")
    }
}
