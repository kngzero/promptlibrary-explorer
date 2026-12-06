import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Actions

/// The page's buttons: copy, show in Finder, save the picture, compare, open in Stack.
@MainActor
final class AoeDocumentActions {
    let document: AoeDocument
    private weak var viewModel: ExplorerViewModel?
    private var window: NSWindow? { ModalKeyGuard.mainBrowserWindow ?? NSApp.keyWindow }

    /// Stack is a web app: it opens a saved .aoe from its own file picker
    /// (Analyze ▸ Open), so "Open in Stack" opens it and shows the file.
    static let stackURL = URL(string: "https://stack.artofficial.world")!

    init(document: AoeDocument, viewModel: ExplorerViewModel?) {
        self.document = document
        self.viewModel = viewModel
    }

    func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([document.url])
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
    /// .aoe comparison, which opens over the page).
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
        viewModel.comparisonSession = AoeComparisonSession(sourceA: sourceA, sourceB: sourceB)
    }

    var canCompare: Bool { viewModel != nil }

    func openInStack() {
        NSWorkspace.shared.open(Self.stackURL)
        NSWorkspace.shared.activateFileViewerSelecting([document.url])
    }
}
