import AppKit
import SwiftUI

// MARK: - NSSearchField wrapper (reliable text input that works with macOS focus system)

/// The browser's search text. v2: drawn without its bezel or magnifier, inside
/// the section bar's pill (BrowserHeaderView), which supplies the magnifier as
/// the Search Mode menu. Keeps the native clear button, ⌘F focusing (via
/// `.focusSearchField`) and click-outside-to-blur, so arrow keys go back to
/// the grid.
struct SearchFieldView: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = "Search"
    /// Called when editing ends (click outside, Return, Esc on an empty field).
    var onEndEditing: (() -> Void)?

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = placeholder
        field.delegate = context.coordinator
        field.maximumRecents = 0
        field.sendsSearchStringImmediately = true
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont(name: AppFontName.medium, size: 13) ?? .systemFont(ofSize: 13)
        // The pill's magnifier is the Search Mode menu, so the field's own goes.
        if let cell = field.cell as? NSSearchFieldCell {
            cell.searchButtonCell = nil
        }

        // Listen for Cmd+F to focus
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.focusField),
            name: .focusSearchField,
            object: nil
        )
        context.coordinator.field = field

        return field
    }

    func updateNSView(_ nsView: NSSearchField, context: Context) {
        context.coordinator.onEndEditing = onEndEditing
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        if nsView.placeholderString != placeholder {
            nsView.placeholderString = placeholder
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    class Coordinator: NSObject, NSSearchFieldDelegate {
        @Binding var text: String
        weak var field: NSSearchField?
        var onEndEditing: (() -> Void)?
        private var outsideClickMonitor: Any?

        init(text: Binding<String>) {
            _text = text
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
            stopOutsideClickMonitoring()
        }

        func controlTextDidChange(_ obj: Notification) {
            if let field = obj.object as? NSSearchField {
                text = field.stringValue
            }
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            startOutsideClickMonitoring()
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            stopOutsideClickMonitoring()
            onEndEditing?()
        }

        @objc func focusField() {
            field?.window?.makeFirstResponder(field)
            field?.selectText(nil)
            startOutsideClickMonitoring()
        }

        @objc func blurField() {
            guard let field, let window = field.window else { return }
            if window.firstResponder === field || window.firstResponder is NSTextView {
                window.makeFirstResponder(nil)
            }
            stopOutsideClickMonitoring()
            onEndEditing?()
        }

        private func startOutsideClickMonitoring() {
            guard outsideClickMonitor == nil else { return }

            outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, let field = self.field, let window = field.window, event.window === window else {
                    return event
                }

                let fieldFrameInWindow = field.convert(field.bounds, to: nil)
                if !fieldFrameInWindow.contains(event.locationInWindow) {
                    self.blurField()
                }

                return event
            }
        }

        private func stopOutsideClickMonitoring() {
            if let outsideClickMonitor {
                NSEvent.removeMonitor(outsideClickMonitor)
                self.outsideClickMonitor = nil
            }
        }
    }
}

// MARK: - Library indexing indicator

struct LibraryIndexingIndicator: View {
    let isIndexing: Bool
    let progress: (done: Int, total: Int)?

    private var helpText: String {
        guard let progress, progress.total > 0 else { return "Indexing library…" }
        return "Indexing \(progress.done)/\(progress.total)"
    }

    var body: some View {
        if isIndexing {
            spinner
        } else {
            // Collapses to nothing between runs; the toolbar item itself stays.
            Color.clear.frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    private var spinner: some View {
        Group {
            if let progress, progress.total > 0 {
                ProgressView(value: Double(min(progress.done, progress.total)), total: Double(progress.total))
            } else {
                ProgressView()
            }
        }
        .progressViewStyle(.circular)
        .controlSize(.small)
        .tint(Color.appAccent)
        .frame(width: 18, height: 18)
        .help(helpText)
        .accessibilityLabel("Library indexing")
        .accessibilityValue(helpText)
    }
}