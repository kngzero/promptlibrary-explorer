import AVFoundation
import SwiftUI

// MARK: - Art Official v2 building blocks
//
// Small pieces of the website's v2 look (prompt-library/v2/app) used by the
// Online Library, sign-in and settings: panels on the ground, pill segmented
// controls, pill search fields, scrim badges and stat tiles.

extension View {
    /// A v2 panel: `panel` fill, `edge` border, radius-panel corners.
    func v2Panel(cornerRadius: CGFloat = AppRadius.panel) -> some View {
        self
            .background(Color.appBackground)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.appBorder, lineWidth: 1)
            )
    }
}

extension View {
    /// A main-window column as a v2 panel: inset on the `ground` with 10 pt
    /// between panels (each column gives 5 pt to a shared edge, 10 pt to the
    /// window's edge). The ground shows through the gaps and under the toolbar.
    func v2ColumnPanel(leading: CGFloat = 5, trailing: CGFloat = 5) -> some View {
        self
            .v2Panel()
            .padding(.leading, leading)
            .padding(.trailing, trailing)
            .padding(.top, 4)
            .padding(.bottom, 10)
            .background(Color.appGround.ignoresSafeArea())
    }
}

/// v2 display title: uppercase Oswald.
struct V2DisplayTitle: View {
    let text: String
    var size: CGFloat = 24

    var body: some View {
        Text(text)
            .font(.appDisplay(size))
            .textCase(.uppercase)
            .foregroundStyle(Color.appPrimaryText)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}

/// v2 segmented control: pill frame on `pill` with a `line` border; the chosen
/// segment is solid `chosen` with `chosen-ink` text. `selected` may be nil
/// (no segment matches, e.g. a custom file-type filter).
struct V2Segmented<Option: Hashable>: View {
    let options: [Option]
    let selected: Option?
    let onSelect: (Option) -> Void
    let title: (Option) -> String
    var accessibilityLabel: String

    init(options: [Option], selection: Binding<Option>, title: @escaping (Option) -> String, accessibilityLabel: String) {
        self.options = options
        self.selected = selection.wrappedValue
        self.onSelect = { selection.wrappedValue = $0 }
        self.title = title
        self.accessibilityLabel = accessibilityLabel
    }

    init(options: [Option], selected: Option?, onSelect: @escaping (Option) -> Void, title: @escaping (Option) -> String, accessibilityLabel: String) {
        self.options = options
        self.selected = selected
        self.onSelect = onSelect
        self.title = title
        self.accessibilityLabel = accessibilityLabel
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let chosen = option == selected
                Button {
                    onSelect(option)
                } label: {
                    Text(title(option))
                        .font(.appSans(13, .semibold))
                        .foregroundStyle(chosen ? Color.appChosenInk : Color.appSecondaryText)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(Capsule().fill(chosen ? Color.appChosen : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.appPill))
        .overlay(Capsule().strokeBorder(Color.appLine, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// v2 search field: a 40pt pill on `pill` with a `line` border.
struct V2SearchField: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.appIcon(13, weight: .semibold))
                .foregroundStyle(Color.appMuted)
                .accessibilityHidden(true)
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Color.appMuted))
                .textFieldStyle(.plain)
                .font(.appSans(13))
                .foregroundStyle(Color.appPrimaryText)
                .accessibilityLabel(placeholder)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.appMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(Capsule().fill(Color.appPill))
        .overlay(Capsule().strokeBorder(Color.appLine, lineWidth: 1))
    }
}

/// v2 chip: a 40pt pill on `pill` with a `line` border (menus, filters).
struct V2ChipLabel: View {
    let title: String
    var icon: String?
    var showsChevron = true

    var body: some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon).font(.appIcon(13, weight: .semibold))
            }
            Text(title).font(.appSans(13, .semibold)).lineLimit(1)
            if showsChevron {
                Image(systemName: "chevron.down").font(.appIcon(9, weight: .bold))
            }
        }
        .foregroundStyle(Color.appPrimaryText)
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(Capsule().fill(Color.appPill))
        .overlay(Capsule().strokeBorder(Color.appLine, lineWidth: 1))
        .contentShape(Capsule())
    }
}

/// A chip with only its icon (narrow windows), same pill as V2ChipLabel.
struct V2IconChipLabel: View {
    let icon: String

    var body: some View {
        Image(systemName: icon)
            .font(.appIcon(13, weight: .semibold))
            .foregroundStyle(Color.appPrimaryText)
            .frame(width: 44, height: 40)
            .background(Capsule().fill(Color.appPill))
            .overlay(Capsule().strokeBorder(Color.appLine, lineWidth: 1))
            .contentShape(Capsule())
    }
}

/// A small badge on an image: scrim at 70% with white text.
struct V2ScrimBadge: View {
    let text: String
    var icon: String?

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.appIcon(8, weight: .bold)) }
            Text(text).font(.appSans(10, .bold)).tracking(0.8)
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Capsule().fill(Color(red: 12 / 255, green: 12 / 255, blue: 13 / 255).opacity(0.7)))
        .accessibilityHidden(true)
    }
}

/// An eyebrow-and-value tile on `card` (the details panel's settings grid).
struct V2StatTile: View {
    let label: String
    let value: String
    var valueColor: Color = .appPrimaryText

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.appEyebrow)
                .tracking(2)
                .textCase(.uppercase)
                .foregroundStyle(Color.appMuted)
                .lineLimit(1)
            Text(value)
                .font(.appSans(13, .semibold))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: AppRadius.tile).fill(Color.appSurface))
        .accessibilityElement(children: .combine)
    }
}

/// Decorative waveform bars, stable for a given seed (audio has no thumbnail).
struct V2WaveformBars: View {
    let seed: String
    var count = 28
    var height: CGFloat = 40
    /// 0…1 of the bars drawn in the played colour.
    var progress: Double = 0
    var barColor: Color = .appMuted
    var playedColor: Color = .appPrimaryText

    var body: some View {
        let heights = Self.heights(seed: seed, count: count)
        HStack(alignment: .center, spacing: 3) {
            ForEach(heights.indices, id: \.self) { index in
                Capsule()
                    .fill(Double(index) / Double(count) < progress ? playedColor : barColor)
                    .frame(width: 3, height: max(4, height * heights[index]))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    static func heights(seed: String, count: Int) -> [CGFloat] {
        var state = UInt64(truncatingIfNeeded: seed.unicodeScalars.reduce(5381) { ($0 << 5) &+ $0 &+ Int($1.value) })
        return (0..<count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return 0.25 + CGFloat((state >> 33) % 1000) / 1333
        }
    }
}

/// A play / pause audio player with waveform progress, for an Online Library audio file.
@MainActor @Observable
final class V2AudioPlayback {
    private(set) var isPlaying = false
    private(set) var progress: Double = 0
    private(set) var current: Double = 0
    private(set) var duration: Double = 0
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var observer: Any?

    func load(_ url: URL) {
        stop()
        let player = AVPlayer(url: url)
        self.player = player
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, let item = self.player?.currentItem else { return }
                let total = item.duration.seconds
                self.current = time.seconds
                if total.isFinite, total > 0 {
                    self.duration = total
                    self.progress = min(1, time.seconds / total)
                }
                if self.progress >= 1 { self.isPlaying = false }
            }
        }
    }

    func toggle() {
        guard let player else { return }
        if isPlaying {
            player.pause()
        } else {
            if progress >= 1 { player.seek(to: .zero) }
            player.play()
        }
        isPlaying.toggle()
    }

    func stop() {
        player?.pause()
        if let observer { player?.removeTimeObserver(observer) }
        observer = nil
        player = nil
        isPlaying = false
        progress = 0
        current = 0
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }
}

/// Lengths of local video and audio files for tile badges ("▶ 0:08"), read
/// once per file version from the container header (no decoding).
actor MediaDurationCache {
    static let shared = MediaDurationCache()
    private var cache: [String: Double] = [:]

    func duration(of url: URL) async -> Double? {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let key = url.standardizedFileURL.path + "|\(modified)"
        if let known = cache[key] { return known > 0 ? known : nil }
        let seconds = (try? await AVURLAsset(url: url).load(.duration))?.seconds ?? 0
        let value = seconds.isFinite && seconds > 0 ? seconds : 0
        if cache.count > 4000 { cache.removeAll() }
        cache[key] = value
        return value > 0 ? value : nil
    }
}

/// v2 sidebar selection: the chosen row is a solid `chosen` pill (white in
/// dark mode). Its content takes the opposite colour scheme, so every token in
/// the row (text, icons, counts) reads dark on the white pill without each row
/// recolouring itself; the pill itself resolves in the window's scheme.
struct V2SidebarChosen: ViewModifier {
    let isChosen: Bool
    var isDropTarget = false
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, isChosen ? (scheme == .dark ? .light : .dark) : scheme)
            .background(
                RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous)
                    .fill(isChosen ? Color.appChosen : (isDropTarget ? Color.appDot.opacity(0.14) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.tile, style: .continuous)
                    .strokeBorder(isDropTarget ? Color.appDot : Color.clear, lineWidth: 1)
            )
    }
}

extension View {
    func v2SidebarChosen(_ isChosen: Bool, dropTarget: Bool = false) -> some View {
        modifier(V2SidebarChosen(isChosen: isChosen, isDropTarget: dropTarget))
    }
}
