import AppKit
import ArtOfficialFormats
import SwiftUI
import UniformTypeIdentifiers

// MARK: - The page

/// A file opened as a page in the main window, over the browser and the
/// details panel (the sidebar stays), like Edit Image and Compare: an .aoe
/// (Stack), a .plib (one Art Official generation), a Mood board or a Story
/// project. Each has the same frame (`FilePageScaffold`): Back, the file's
/// badge and name, Show in Finder and Done; the file on the stage; an inspector
/// ending in two small actions above one large main action.
enum FilePage {
    case aoe(AoeDocument)
    case plib(PlibPageModel)
    case story(StoryPageModel)
    case moodboard(MoodboardPageModel)

    var url: URL {
        switch self {
        case .aoe(let document): return document.url
        case .plib(let model): return model.document.url
        case .story(let model): return model.url
        case .moodboard(let model): return model.url
        }
    }

    /// The kinds that open as a page.
    static func canOpen(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return FileHelpers.isAoeFile(name) || FileHelpers.isPlibFile(name)
            || FileHelpers.isArtOfficialDocumentFile(name)
    }

    /// Reads the file off the main actor. Nil when it can't be read as its kind.
    @MainActor
    static func load(_ url: URL) async -> FilePage? {
        let name = url.lastPathComponent
        if FileHelpers.isAoeFile(name) {
            let document = await Task.detached(priority: .userInitiated) { AoeDocument.load(from: url) }.value
            return document.map { .aoe($0) }
        }
        if FileHelpers.isPlibFile(name) {
            let document = await Task.detached(priority: .userInitiated) { PlibDocument.load(from: url) }.value
            return document.map { .plib(PlibPageModel(document: $0)) }
        }
        switch await ArtOfficialDocumentParser.shared.parse(at: url) {
        case .story(let story):
            return .story(StoryPageModel(url: url, document: story))
        case .moodboard(let board):
            let aspects = await Task.detached(priority: .userInitiated) { MoodboardPageModel.tileAspects(for: board) }.value
            return .moodboard(MoodboardPageModel(url: url, board: board, tileAspects: aspects))
        case nil:
            return nil
        }
    }

    /// Keys this page uses itself (stepping, playing, enlarging). True when handled.
    @MainActor
    func handleKey(_ keyCode: UInt16) -> Bool {
        switch self {
        case .aoe: return false
        case .plib(let model): return model.handleKey(keyCode)
        case .story(let model): return model.handleKey(keyCode)
        case .moodboard(let model): return model.handleKey(keyCode)
        }
    }

    /// Stops anything still playing (the animatic, a video) as the page goes.
    @MainActor
    func tearDown() {
        switch self {
        case .aoe: break
        case .plib(let model): model.tearDown()
        case .story(let model): model.stopAnimatic()
        case .moodboard: break
        }
    }
}

// MARK: - Page state

extension ExplorerViewModel {
    var isFilePageActive: Bool { filePage != nil }

    /// Opens `url` as its file page. False when its kind has no page (the
    /// caller falls back); an unreadable file shows a toast instead.
    @discardableResult
    func openFilePage(_ url: URL) -> Bool {
        let url = url.standardizedFileURL
        guard FilePage.canOpen(url), CloudFileStatus.isLocallyAvailable(url) else { return false }
        let token = UUID()
        filePageLoadToken = token
        Task { @MainActor in
            let page = await FilePage.load(url)
            guard self.filePageLoadToken == token else { return }
            self.filePageLoadToken = nil
            guard let page else {
                self.showToast("Couldn't read \"\(url.lastPathComponent)\"", type: .error)
                return
            }
            if self.isComparePageActive { self.closeComparePage() }
            self.filePage?.tearDown()
            withAnimation(.easeInOut(duration: 0.12)) { self.filePage = page }
        }
        return true
    }

    func closeFilePage() {
        filePageLoadToken = nil
        guard let page = filePage else { return }
        page.tearDown()
        withAnimation(.easeInOut(duration: 0.12)) { filePage = nil }
        ModalKeyGuard.mainBrowserWindow?.makeFirstResponder(nil)
    }

    /// Esc and ⌘[ go back to the browser; the page's own keys come first, and
    /// the browser's bare keys stop here so nothing acts on the hidden grid.
    func handleFilePageKey(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard let page = filePage else { return false }
        if modifiers.contains(.command) {
            if characters == "[", !modifiers.contains(.shift) {
                closeFilePage()
                return true
            }
            return false
        }
        if modifiers.contains(.control) || modifiers.contains(.option) { return false }
        if page.handleKey(keyCode) { return true }
        switch keyCode {
        case KeyCode.escape.rawValue:
            closeFilePage()
            return true
        case KeyCode.leftArrow.rawValue, KeyCode.rightArrow.rawValue, KeyCode.upArrow.rawValue, KeyCode.downArrow.rawValue,
             KeyCode.returnKey.rawValue, KeyCode.space.rawValue, KeyCode.delete.rawValue, KeyCode.forwardDelete.rawValue:
            return true
        default:
            break
        }
        if let characters, CullAction(keyCharacters: characters) != nil { return true }
        return false
    }
}

/// Mounts the open file page.
struct FilePageHost: View {
    @Environment(ExplorerViewModel.self) private var vm
    let page: FilePage

    var body: some View {
        switch page {
        case .aoe(let document): AoePageView(document: document, viewModel: vm)
        case .plib(let model): PlibPageView(model: model)
        case .story(let model): StoryPageView(model: model)
        case .moodboard(let model): MoodboardPageView(model: model)
        }
    }
}

// MARK: - Frame

/// The file's badge: a white page with its kind at the foot ("AOE", "PLIB").
struct FileBadge: View {
    let text: String
    var fontSize: CGFloat = 8

    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.appPrimaryText)
            Text(text)
                .font(.appDisplay(fontSize))
                .foregroundStyle(Color.appChosenInk)
                .padding(.bottom, 3)
        }
        .frame(width: 22, height: 26)
        .accessibilityHidden(true)
    }
}

/// One of the page's footer buttons.
struct FilePageAction {
    let title: String
    let help: String
    var isEnabled = true
    let perform: () -> Void
}

/// The frame every file page shares: header, the file on the left (`stage`),
/// the 340 pt inspector on the right with its actions pinned at the foot.
struct FilePageScaffold<Stage: View, Inspector: View>: View {
    @Environment(ExplorerViewModel.self) private var vm
    let url: URL
    let badge: String
    var badgeFontSize: CGFloat = 8
    let subtitle: String
    var footerNote: String?
    let secondaryActions: [FilePageAction]
    let primaryAction: FilePageAction
    @ViewBuilder var stage: () -> Stage
    @ViewBuilder var inspector: () -> Inspector

    /// Another page or the sidebar took over: this one makes way.
    private var isCoveredByAnotherPage: Bool {
        vm.isEditorPageActive || vm.isTrimPageActive || vm.isComparePageActive
            || vm.isMapTimelinePageActive || vm.isSimilarImagesPageActive || OnlineLibraryStore.shared.isPageOpen
    }

    var body: some View {
        VStack(spacing: 12) {
            header
            HStack(spacing: 12) {
                stage()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 0) { inspector() }
                    }
                    .scrollIndicators(.automatic)
                    footer
                        .padding(.top, 2)
                }
                .padding(18)
                .frame(width: 340)
                .frame(maxHeight: .infinity)
                .v2Panel()
            }
        }
        .padding(.top, 4)
        .background(Color.appGround)
        .onChange(of: vm.comparePageNavigationKey) { _, _ in vm.closeFilePage() }
        .onChange(of: isCoveredByAnotherPage) { _, covered in
            if covered { vm.closeFilePage() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(url.lastPathComponent)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { vm.closeFilePage() } label: {
                Image(systemName: "chevron.left")
                    .font(.appIcon(13, weight: .semibold))
            }
            .buttonStyle(InspectorRoundButtonStyle(diameter: 34))
            .help("Back (⌘[)")
            .accessibilityLabel("Back to the browser")
            FileBadge(text: badge, fontSize: badgeFontSize)
                .padding(.leading, 4)
            Text(url.lastPathComponent.uppercased())
                .font(.appDisplay(22))
                .foregroundStyle(Color.appPrimaryText)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.appSans(12))
                .foregroundStyle(Color.appMuted)
                .lineLimit(1)
                .layoutPriority(-1)
            Spacer(minLength: AppSpacing.lg)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                Image(systemName: "folder")
                    .font(.appIcon(14, weight: .medium))
            }
            .buttonStyle(InspectorRoundButtonStyle(diameter: 34))
            .help("Show in Finder")
            .accessibilityLabel("Show in Finder")
            // Esc is owned by the key monitor (no key equivalent here).
            Button("Done") { vm.closeFilePage() }
                .buttonStyle(InspectorChipButtonStyle(filled: true, height: 38))
                .help("Back to the browser (Esc)")
        }
        .frame(minHeight: 34)
    }

    /// The two lesser actions side by side, then the main action, large.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle().fill(Color.appLine).frame(height: 1)
            if let footerNote {
                Text(footerNote)
                    .font(.appCaption)
                    .foregroundStyle(Color.appMuted)
            }
            HStack(spacing: 10) {
                ForEach(secondaryActions.indices, id: \.self) { index in
                    let action = secondaryActions[index]
                    Button(action.title, action: action.perform)
                        .buttonStyle(InspectorChipButtonStyle(height: 44, fullWidth: true, horizontalPadding: 8))
                        .disabled(!action.isEnabled)
                        .help(action.help)
                }
            }
            Button(primaryAction.title, action: primaryAction.perform)
                .buttonStyle(InspectorChipButtonStyle(filled: true, height: 52, fullWidth: true, prominent: true))
                .disabled(!primaryAction.isEnabled)
                .help(primaryAction.help)
        }
    }
}

// MARK: - Inspector pieces

/// A round copy button for a section's header row (placed as an overlay: a
/// button can't live inside the header's own fold button).
struct PageCopyButton: View {
    let text: String
    var help = "Copy"
    @State private var copied = false

    var body: some View {
        Button {
            ClipboardService.copyString(text)
            withAnimation(.easeOut(duration: 0.15)) { copied = true }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(.easeOut(duration: 0.2)) { copied = false }
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.appIcon(11, weight: .semibold))
        }
        .buttonStyle(InspectorRoundButtonStyle(diameter: 28))
        .disabled(text.isEmpty)
        .help(copied ? "Copied" : help)
        .accessibilityLabel(copied ? "Copied" : help)
    }
}

/// Text in a sunken, scrolling box (prompts, notes).
struct InspectorTextBox: View {
    let text: String
    var placeholder = ""
    var height: CGFloat = 130

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? placeholder : text)
                .font(.appBody)
                .lineSpacing(3)
                .foregroundStyle(text.isEmpty ? Color.appMuted : Color.appSecondaryText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.appGround))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.appLine, lineWidth: 1))
    }
}

/// Label / value rows ("Model  Seedance 2.5").
struct InspectorFactsGrid: View {
    let rows: [(label: String, value: String)]
    var labelWidth: CGFloat = 86

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 9) {
            ForEach(rows.indices, id: \.self) { index in
                GridRow {
                    Text(rows[index].label)
                        .font(.appCallout)
                        .foregroundStyle(Color.appMuted)
                        .frame(width: labelWidth, alignment: .leading)
                    Text(rows[index].value)
                        .font(.appCallout)
                        .foregroundStyle(Color.appPrimaryText)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// Small rounded tags (characters, locations, tags).
struct InspectorPills: View {
    let items: [String]

    var body: some View {
        PromptFlowLayout(spacing: 6) {
            ForEach(items, id: \.self) { item in
                Text(item)
                    .font(.appSans(11, .semibold))
                    .foregroundStyle(Color.appSecondaryText)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Capsule().fill(Color.appPill))
            }
        }
    }
}

/// The file's JSON, folded closed, with embedded media shortened.
struct RawJSONSection: View {
    let text: String

    var body: some View {
        InspectorSection("Raw JSON", initiallyExpanded: false) {
            ScrollView([.vertical, .horizontal]) {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.appSecondaryText)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 220)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.appGround))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.appLine, lineWidth: 1))
        }
    }
}

/// A short caption under the stage ("Story wrote this file …").
struct StageCaption: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.appCaption)
            .foregroundStyle(Color.appMuted)
            .multilineTextAlignment(.center)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity)
    }
}

/// A dark, rounded label on top of a picture ("Output", "1A", "0:06").
struct StageTag: View {
    let text: String
    var height: CGFloat = 22

    var body: some View {
        Text(text)
            .font(.appSans(height > 20 ? 11 : 10, .bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, height > 20 ? 9 : 6)
            .frame(height: height)
            .background(Capsule().fill(Color.black.opacity(0.72)))
    }
}

/// An embedded picture decoded off the main actor at `maxPixelSize`.
struct EmbeddedPicture: View {
    let image: EmbeddedImage?
    var maxPixelSize = 800
    var contentMode: ContentMode = .fill

    @State private var decoded: NSImage?

    var body: some View {
        ZStack {
            if let decoded {
                Image(nsImage: decoded)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: contentMode)
            } else {
                Rectangle().fill(Color.appPill)
                if image == nil {
                    Image(systemName: "photo")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(Color.appMuted)
                }
            }
        }
        .task(id: maxPixelSize) {
            guard let image else { return }
            let size = maxPixelSize
            let cg = await Task.detached(priority: .userInitiated) { image.cgImage(maxPixelSize: size) }.value
            if let cg { decoded = NSImage(cgImage: cg, size: .zero) }
        }
    }
}

// MARK: - Shared file actions

@MainActor
enum FilePageIO {
    static var window: NSWindow? { ModalKeyGuard.mainBrowserWindow ?? NSApp.keyWindow }

    /// Save panel next to `source`; writes `data()` to the chosen place.
    static func save(suggestedName: String, next source: URL, contentTypes: [UTType], data: @escaping () -> Data?) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = contentTypes
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName
        panel.directoryURL = source.deletingLastPathComponent()
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let target = panel.url else { return }
            do {
                guard let bytes = data() else { throw CocoaError(.fileWriteUnknown) }
                try bytes.write(to: target, options: .atomic)
            } catch {
                let alert = NSAlert(error: error)
                alert.messageText = "Couldn't save \"\(target.lastPathComponent)\""
                alert.beginSheetModal(for: window)
            }
        }
    }

    /// Folder picker next to `source`; hands the chosen folder to `write`.
    static func chooseFolder(next source: URL, message: String, prompt: String, write: @escaping (URL) -> Void) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        panel.message = message
        panel.directoryURL = source.deletingLastPathComponent()
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let folder = panel.url else { return }
            write(folder)
        }
    }

    /// PNG bytes for a picture without bytes of its own.
    static func pngData(_ image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    /// A browser entry for `url`, for the view model's file actions.
    static func entry(for url: URL) -> FileEntry {
        FileEntry(url: url, isDirectory: false)
    }
}
