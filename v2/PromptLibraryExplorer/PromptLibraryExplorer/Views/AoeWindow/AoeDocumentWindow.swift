import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A document window for one .aoe file (Art Official Element, written by
/// Stack): its picture on the left, Stack's analysis in an inspector on the
/// right. One window per file; opening the same file again brings it forward.
/// Opened from the browser (double-click / Open) and from Finder.
/// Esc or ⌘W closes it.
@MainActor
final class AoeDocumentWindows {
    private static var open: [String: AoeDocumentWindowController] = [:]

    /// Shows `url` in its own window (or focuses the one already open).
    /// Returns false when the file isn't readable .aoe JSON.
    @discardableResult
    static func show(_ url: URL, viewModel: ExplorerViewModel?) -> Bool {
        let key = url.standardizedFileURL.path
        if let existing = open[key] {
            existing.window?.makeKeyAndOrderFront(nil)
            return true
        }
        guard let document = AoeDocument.load(from: url) else {
            viewModel?.showToast("Couldn't read \"\(url.lastPathComponent)\" as an .aoe file", type: .error)
            return false
        }
        let controller = AoeDocumentWindowController(document: document, viewModel: viewModel)
        controller.onClose = { open[key] = nil }
        open[key] = controller
        controller.present(cascadingFrom: open.values.compactMap(\.window).last { $0 !== controller.window })
        return true
    }
}

@MainActor
final class AoeDocumentWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    var onClose: (() -> Void)?
    private let aoe: AoeDocument
    private weak var viewModel: ExplorerViewModel?

    private static let titleItem = NSToolbarItem.Identifier("aoe.title")
    private static let revealItem = NSToolbarItem.Identifier("aoe.reveal")

    init(document: AoeDocument, viewModel: ExplorerViewModel?) {
        self.aoe = document
        self.viewModel = viewModel
        let window = AoeDocumentNSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)

        window.isReleasedWhenClosed = false
        window.title = document.fileName   // Window menu / Mission Control
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(Color.appGround)
        window.minSize = CGSize(width: 900, height: 600)
        window.tabbingMode = .disallowed
        window.representedURL = document.url
        // Follow the browser's Dark / Light choice.
        window.appearance = ModalKeyGuard.mainBrowserWindow?.effectiveAppearance
        window.delegate = self

        // A unified toolbar gives the full-height title bar; its items are the
        // centred file identity and Show in Finder.
        let toolbar = NSToolbar(identifier: "AoeDocumentToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.centeredItemIdentifier = Self.titleItem
        window.toolbar = toolbar
        window.toolbarStyle = .unified

        let actions = AoeDocumentActions(document: document, window: window, viewModel: viewModel)
        window.contentView = NSHostingView(rootView: AoeDocumentView(document: document, actions: actions))
        window.onCancel = { [weak window] in window?.performClose(nil) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func present(cascadingFrom previous: NSWindow?) {
        guard let window else { return }
        if let previous {
            // A little down and right of the last .aoe window.
            window.setFrameTopLeftPoint(CGPoint(x: previous.frame.minX + 26, y: previous.frame.maxY - 26))
        } else {
            window.center()
        }
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.titleItem, .flexibleSpace, Self.revealItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        switch itemIdentifier {
        case Self.titleItem:
            item.view = Self.hosting(AoeTitleIdentity(fileName: aoe.fileName))
            item.label = aoe.fileName
        case Self.revealItem:
            let url = aoe.url
            item.view = Self.hosting(
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: {
                    Image(systemName: "folder")
                        .font(.appIcon(13, weight: .semibold))
                }
                .buttonStyle(InspectorRoundButtonStyle(diameter: 32))
                .help("Show in Finder")
                .accessibilityLabel("Show in Finder")
            )
            item.label = "Show in Finder"
        default:
            return nil
        }
        return item
    }

    private static func hosting<V: View>(_ view: V) -> NSView {
        let host = NSHostingView(rootView: view)
        host.frame.size = host.fittingSize
        return host
    }
}

/// Esc closes (⌘W comes from File ▸ Close).
final class AoeDocumentNSWindow: NSWindow {
    var onCancel: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

// MARK: - Actions

/// The window's buttons: copy, save the picture, compare, open in Stack.
@MainActor
final class AoeDocumentActions {
    let document: AoeDocument
    private weak var window: NSWindow?
    private weak var viewModel: ExplorerViewModel?

    /// Stack is a web app: it opens a saved .aoe from its own file picker
    /// (Analyze ▸ Open), so "Open in Stack" opens it and shows the file.
    static let stackURL = URL(string: "https://stack.artofficial.world")!

    init(document: AoeDocument, window: NSWindow, viewModel: ExplorerViewModel?) {
        self.document = document
        self.window = window
        self.viewModel = viewModel
    }

    func copyPrompt() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(document.fullPrompt, forType: .string)
    }

    var canSaveImage: Bool { document.image != nil }

    func saveImage() {
        guard let window, let image = document.image else { return }
        let isPNGData = document.mimeType?.lowercased() == "image/png" && document.imageData != nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = document.url.deletingPathExtension().lastPathComponent + ".png"
        panel.directoryURL = document.url.deletingLastPathComponent()
        panel.beginSheetModal(for: window) { [document] response in
            guard response == .OK, let target = panel.url else { return }
            let data: Data?
            if isPNGData {
                data = document.imageData
            } else if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                data = rep.representation(using: .png, properties: [:])
            } else {
                data = nil
            }
            do {
                guard let data else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: target, options: .atomic)
            } catch {
                let alert = NSAlert(error: error)
                alert.messageText = "Couldn't save the picture"
                alert.beginSheetModal(for: window)
            }
        }
    }

    /// Pick another .aoe, then show the two side by side (the browser's
    /// .aoe comparison, which opens over the main window).
    func compare() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "aoe") ?? .json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = document.url.deletingLastPathComponent()
        panel.message = "Choose an .aoe to compare with \"\(document.fileName)\"."
        panel.prompt = "Compare"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let other = panel.url, let self else { return }
            Task { @MainActor in await self.openComparison(with: other) }
        }
    }

    private func openComparison(with other: URL) async {
        guard let viewModel else { return }
        guard let sourceA = await AoeParser.shared.parse(at: document.url),
              let sourceB = await AoeParser.shared.parse(at: other)
        else {
            viewModel.showToast("Unable to load both .aoe files", type: .error)
            return
        }
        ModalKeyGuard.mainBrowserWindow?.makeKeyAndOrderFront(nil)
        viewModel.comparisonSession = AoeComparisonSession(sourceA: sourceA, sourceB: sourceB)
    }

    var canCompare: Bool { viewModel != nil }

    func openInStack() {
        NSWorkspace.shared.open(Self.stackURL)
        NSWorkspace.shared.activateFileViewerSelecting([document.url])
    }
}
