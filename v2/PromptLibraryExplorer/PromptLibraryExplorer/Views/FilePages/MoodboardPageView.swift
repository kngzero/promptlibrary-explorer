import ArtOfficialFormats
import SwiftUI

/// The Mood page's state: the selected tile and the one shown larger.
@MainActor
@Observable
final class MoodboardPageModel {
    let url: URL
    let board: Moodboard
    /// Width / height of each tile, read once when the page opens.
    let tileAspects: [String: CGFloat]
    let modified: Date?
    var selectedTileID: String?
    var enlargedTileID: String?

    init(url: URL, board: Moodboard, tileAspects: [String: CGFloat]) {
        self.url = url
        self.board = board
        self.tileAspects = tileAspects
        self.modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// Image tiles' aspect ratios (decoding only each picture's header).
    nonisolated static func tileAspects(for board: Moodboard) -> [String: CGFloat] {
        var aspects: [String: CGFloat] = [:]
        for tile in board.tiles {
            switch tile.content {
            case .image(let assetID, _, _):
                if let size = board.asset(id: assetID)?.image.pixelSize(), size.width > 0, size.height > 0 {
                    aspects[tile.id] = size.width / size.height
                }
            case .color:
                aspects[tile.id] = 1
            case .text:
                aspects[tile.id] = 1.4
            }
        }
        return aspects
    }

    var tiles: [MoodboardTile] { board.tiles }

    var columnCount: Int { min(max(board.columns, 2), 6) }

    var imageCount: Int { board.imageTileCount }

    var notes: [String] {
        tiles.compactMap { tile in
            if case .text(let text, _, _, _, _, _) = tile.content {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            return nil
        }
    }

    var palette: [String] { ArtOfficialTextExport.normalizedPalette(board.palette) }

    /// "Mood Board · from Mood · 12 images"
    var subtitle: String {
        "Mood Board · from Mood · \(imageCount) image\(imageCount == 1 ? "" : "s")"
    }

    /// Tiles placed into columns, each going to the shortest column so far.
    func masonryColumns() -> [[MoodboardTile]] {
        var columns = Array(repeating: [MoodboardTile](), count: columnCount)
        var heights = Array(repeating: CGFloat(0), count: columnCount)
        for tile in tiles {
            let shortest = heights.indices.min(by: { heights[$0] < heights[$1] }) ?? 0
            columns[shortest].append(tile)
            heights[shortest] += 1 / max(tileAspects[tile.id] ?? 1, 0.2)
        }
        return columns
    }

    // MARK: Selection

    private var selectedIndex: Int? { tiles.firstIndex(where: { $0.id == selectedTileID }) }

    func select(_ tile: MoodboardTile) {
        selectedTileID = tile.id
    }

    func enlarge(_ tile: MoodboardTile) {
        selectedTileID = tile.id
        withAnimation(.easeOut(duration: 0.15)) { enlargedTileID = tile.id }
    }

    func closeEnlarged() {
        withAnimation(.easeOut(duration: 0.15)) { enlargedTileID = nil }
    }

    func step(_ delta: Int) {
        guard !tiles.isEmpty else { return }
        let next = min(max((selectedIndex ?? -1) + delta, 0), tiles.count - 1)
        selectedTileID = tiles[next].id
        if enlargedTileID != nil { enlargedTileID = tiles[next].id }
    }

    func handleKey(_ keyCode: UInt16) -> Bool {
        switch keyCode {
        case KeyCode.escape.rawValue where enlargedTileID != nil:
            closeEnlarged()
            return true
        case KeyCode.leftArrow.rawValue, KeyCode.upArrow.rawValue:
            step(-1)
            return true
        case KeyCode.rightArrow.rawValue, KeyCode.downArrow.rawValue:
            step(1)
            return true
        case KeyCode.space.rawValue, KeyCode.returnKey.rawValue:
            if enlargedTileID != nil {
                closeEnlarged()
            } else if let index = selectedIndex ?? (tiles.isEmpty ? nil : 0) {
                enlarge(tiles[index])
            }
            return true
        default:
            return false
        }
    }
}

/// A Mood board (.mlmboard, from Mood): the board as a masonry collage on the
/// left (click a picture to see it larger); the palette, the board's notes and
/// its details in the inspector. Open in Mood is the main action.
struct MoodboardPageView: View {
    @Environment(ExplorerViewModel.self) private var vm
    let model: MoodboardPageModel

    var body: some View {
        FilePageScaffold(
            url: model.url,
            badge: "MOOD",
            badgeFontSize: 6.5,
            subtitle: model.subtitle,
            secondaryActions: [
                FilePageAction(title: "Export Board…", help: "Save the whole board as one PNG") {
                    vm.exportRenderedImage(of: FilePageIO.entry(for: model.url))
                },
                FilePageAction(title: "Save Images…", help: "Save every image on the board", isEnabled: model.imageCount > 0) {
                    vm.extractEmbeddedImages(from: FilePageIO.entry(for: model.url))
                },
            ],
            primaryAction: FilePageAction(title: "Open in Mood", help: "Open this board in Mood") {
                vm.openInOwnerApp(url: model.url, kind: .moodboard)
            }
        ) {
            VStack(spacing: 14) {
                boardStage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .taskStage()
                StageCaption(text: "Click an image to see it larger · ← → step · Mood wrote this file, Explorer only reads it")
            }
        } inspector: {
            paletteSection
            if !model.notes.isEmpty {
                InspectorSection("Notes") {
                    InspectorTextBox(text: model.notes.joined(separator: "\n\n"), height: 110)
                }
            }
            InspectorSection("Board") {
                InspectorFactsGrid(rows: boardRows)
            }
        }
    }

    // MARK: Board

    private var boardStage: some View {
        ZStack {
            ScrollView {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(model.masonryColumns().enumerated()), id: \.offset) { _, column in
                        VStack(spacing: 10) {
                            ForEach(column) { tile in
                                tileView(tile)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                }
                .padding(14)
            }
            .scrollIndicators(.automatic)
            .opacity(model.enlargedTileID == nil ? 1 : 0)

            if let id = model.enlargedTileID, let tile = model.tiles.first(where: { $0.id == id }) {
                enlargedView(tile)
                    .transition(.opacity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func tileView(_ tile: MoodboardTile) -> some View {
        let isSelected = tile.id == model.selectedTileID
        return tileContent(tile, maxPixelSize: 700)
            .aspectRatio(model.tileAspects[tile.id] ?? 1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.appPrimaryText, lineWidth: 2)
                    .padding(-2)
                    .opacity(isSelected ? 1 : 0)
            )
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { model.enlarge(tile) }
            .onTapGesture {
                if tile.assetId != nil { model.enlarge(tile) } else { model.select(tile) }
            }
            .help(tile.caption ?? "")
            .accessibilityElement()
            .accessibilityLabel(tileLabel(tile))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private func tileContent(_ tile: MoodboardTile, maxPixelSize: Int) -> some View {
        switch tile.content {
        case .image(let assetID, _, _):
            EmbeddedPicture(image: model.board.asset(id: assetID)?.image, maxPixelSize: maxPixelSize)
        case .color(let hex):
            Rectangle().fill(Color(hexString: hex) ?? Color.appPill)
                .overlay(alignment: .bottomLeading) {
                    Text(hex.uppercased())
                        .font(.appSans(10, .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .shadow(color: .black.opacity(0.4), radius: 2)
                        .padding(8)
                }
        case .text(let text, let textHex, let backgroundHex, _, _, let bold):
            ZStack {
                Rectangle().fill(backgroundHex.flatMap { Color(hexString: $0) } ?? Color.appSurface)
                Text(text)
                    .font(.appSans(12, bold ? .bold : .medium))
                    .foregroundStyle(textHex.flatMap { Color(hexString: $0) } ?? Color.appPrimaryText)
                    .multilineTextAlignment(.center)
                    .padding(12)
            }
        }
    }

    private func enlargedView(_ tile: MoodboardTile) -> some View {
        VStack(spacing: 12) {
            tileContent(tile, maxPixelSize: 2400)
                .aspectRatio(model.tileAspects[tile.id] ?? 1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 30, y: 20)
                .id(tile.id)
            if let caption = tile.caption, !caption.isEmpty {
                Text(caption)
                    .font(.appCallout)
                    .foregroundStyle(Color.appSecondaryText)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { model.closeEnlarged() }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                Button { model.step(-1) } label: { Image(systemName: "chevron.left").font(.appIcon(11, weight: .semibold)) }
                    .buttonStyle(InspectorRoundButtonStyle(diameter: 28))
                    .help("Previous (←)")
                Button { model.step(1) } label: { Image(systemName: "chevron.right").font(.appIcon(11, weight: .semibold)) }
                    .buttonStyle(InspectorRoundButtonStyle(diameter: 28))
                    .help("Next (→)")
                Button { model.closeEnlarged() } label: { Image(systemName: "xmark").font(.appIcon(11, weight: .semibold)) }
                    .buttonStyle(InspectorRoundButtonStyle(diameter: 28))
                    .help("Back to the board (Esc)")
            }
            .padding(12)
        }
    }

    private func tileLabel(_ tile: MoodboardTile) -> String {
        switch tile.content {
        case .image(let assetID, _, _): return tile.caption ?? model.board.asset(id: assetID)?.name ?? "Image"
        case .color(let hex): return "Colour \(hex)"
        case .text(let text, _, _, _, _, _): return text
        }
    }

    // MARK: Inspector

    private var paletteSection: some View {
        InspectorSection("Palette", showsRule: false) {
            if model.palette.isEmpty {
                Text("No palette on this board.")
                    .font(.appCallout)
                    .foregroundStyle(Color.appMuted)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 10) {
                    ForEach(model.palette, id: \.self) { hex in
                        Button {
                            ClipboardService.copyString(hex)
                            vm.showToast("Copied \(hex)", type: .success)
                        } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(hexString: hex) ?? .clear)
                                    .aspectRatio(1, contentMode: .fit)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                                    )
                                Text(hex)
                                    .font(.appSans(9, .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.appMuted)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("Copy \(hex)")
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if !model.palette.isEmpty {
                PageCopyButton(text: model.palette.joined(separator: "\n"), help: "Copy Palette")
            }
        }
    }

    private var boardRows: [(label: String, value: String)] {
        let board = model.board
        var rows: [(String, String)] = []
        let title = board.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty, !board.hideTitle { rows.append(("Title", title)) }
        var items = ["\(model.imageCount) image\(model.imageCount == 1 ? "" : "s")"]
        let colours = board.tiles.filter { if case .color = $0.content { return true } else { return false } }.count
        if colours > 0 { items.append("\(colours) colour\(colours == 1 ? "" : "s")") }
        if !model.notes.isEmpty { items.append("\(model.notes.count) note\(model.notes.count == 1 ? "" : "s")") }
        rows.append(("Items", items.joined(separator: " · ")))
        let layout = board.layoutMode.rawValue.capitalized
        rows.append(("Layout", "\(layout) · \(board.columns) column\(board.columns == 1 ? "" : "s")"))
        if board.aspectRatio != "auto" { rows.append(("Canvas", board.aspectRatio)) }
        if let modified = model.modified {
            rows.append(("Updated", modified.formatted(date: .abbreviated, time: .shortened)))
        }
        return rows
    }
}

private extension Color {
    /// A board colour ("#RGB" / "#RRGGBB"); nil when it isn't valid hex.
    init?(hexString: String) {
        guard let hex = ArtOfficialTextExport.normalizedPalette([hexString]).first else { return nil }
        self.init(hex: hex)
    }
}
