import Foundation

/// Preview on Device (Services/DevicePreview): what the device shows, and the
/// device's swipes stepping through Explorer.
extension ExplorerViewModel {
    /// The open file page (and the part of it in view), else the lightbox's
    /// item, else the selected item.
    var devicePreviewTarget: DevicePreviewTarget? {
        if let page = filePage {
            let variant: String?
            switch page {
            case .aoe: variant = nil
            case .plib(let model): variant = "\(model.outputIndex)"
            case .story(let model): variant = model.selectedShotID
            case .moodboard(let model): variant = model.enlargedTileID
            }
            return DevicePreviewTarget(url: page.url, variant: variant)
        }
        let items = processedFolderContents
        let index = lightboxOpen ? lightboxIndex : selectedItemIndex
        guard index >= 0, index < items.count else { return nil }
        return DevicePreviewTarget(url: items[index].url, index: index, count: items.count)
    }

    /// A swipe on the device: the next or previous shot / output / tile on a
    /// file page, else the next or previous previewable item.
    func devicePreviewStep(_ delta: Int) {
        if let page = filePage {
            switch page {
            case .aoe: break
            case .plib(let model): model.step(delta)
            case .story(let model):
                model.stopAnimatic()
                model.step(delta)
            case .moodboard(let model): model.step(delta)
            }
            return
        }
        let items = processedFolderContents
        guard !items.isEmpty, delta != 0 else { return }
        var index = (lightboxOpen ? lightboxIndex : selectedItemIndex) + delta
        while index >= 0, index < items.count {
            if FileHelpers.isPreviewable(items[index]) {
                if lightboxOpen { lightboxIndex = index }
                selectItem(at: index)
                return
            }
            index += delta
        }
    }
}
