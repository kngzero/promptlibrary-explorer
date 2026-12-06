import SwiftUI

/// View ▸ Compare Images (and the grid's context menu): a full page over the
/// content browser and the details panel, on the ground like the editor (the
/// design's header, rounded panes with a caption bar, a hint line) — the
/// sidebar stays, the browser keeps running underneath and is shown exactly
/// as it was when the page closes (Done, Esc, View ▸ Show Browser, or
/// navigating in the sidebar).
///
/// Inspection only: there is no trash / delete affordance on this page, and
/// the key monitor swallows the browser's keys (Delete, ⇧Delete, arrows…)
/// while it's up.
struct ComparePageView: View {
    @Environment(ExplorerViewModel.self) private var vm
    let model: CompareCanvasModel

    var body: some View {
        VStack(spacing: 12) {
            TaskPageHeader(systemImage: "rectangle.split.2x1", title: "Compare Images", subtitle: "") {
                CompareHeaderControls(model: model)
                // Esc is owned by the key monitor (no key equivalent here).
                Button("Done") { vm.closeComparePage() }
                    .buttonStyle(InspectorChipButtonStyle(filled: true, height: 38))
                    .help("Back to the browser (Esc)")
            }
            CompareCanvasView(model: model)
            Text(hint)
                .font(.appCaption)
                .foregroundStyle(Color.appMuted)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
        .padding(.top, 4)
        .background(Color.appGround)
        // Navigating the sidebar (folder, collection, smart folder, listing)
        // means "show me the browser": the page makes way.
        .onChange(of: vm.comparePageNavigationKey) { _, _ in
            vm.closeComparePage()
        }
        .onChange(of: vm.isSimilarImagesPageActive) { _, active in
            if active { vm.closeComparePage() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Compare Images")
    }

    private var hint: String {
        "\(model.items.count) files · pinch or scroll to zoom, drag to pan, every pane follows · double-click for 100 %"
    }
}

/// The Compare page header's controls, as in the design: the layout pill, the
/// wipe's orientation and swap, and a zoom chip whose menu also holds the
/// framing and (with more than two files) the wipe's A and B.
struct CompareHeaderControls: View {
    @Bindable var model: CompareCanvasModel

    var body: some View {
        HStack(spacing: 10) {
            ComparePill(options: CompareMode.allCases, selected: model.state.mode, title: \.title) {
                model.state.mode = $0
            }
            .accessibilityLabel("Layout")

            if model.state.mode == .wipe {
                Button {
                    model.state.wipeOrientation = model.state.wipeOrientation == .vertical ? .horizontal : .vertical
                } label: {
                    Image(systemName: model.state.wipeOrientation == .vertical ? "rectangle.split.2x1" : "rectangle.split.1x2")
                        .font(.appIcon(14, weight: .medium))
                }
                .buttonStyle(InspectorRoundButtonStyle(diameter: 34))
                .help(model.state.wipeOrientation == .vertical ? "Horizontal divider (A on top)" : "Vertical divider (A on the left)")
                .accessibilityLabel("Divider orientation")
                .accessibilityValue(model.state.wipeOrientation.title)

                Button { model.state.swapWipe() } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.appIcon(14, weight: .medium))
                }
                .buttonStyle(InspectorRoundButtonStyle(diameter: 34))
                .help("Swap A and B")
                .accessibilityLabel("Swap A and B")
            }

            zoomMenu
        }
    }

    private var zoomLabel: String {
        CompareZoomPreset.matching(model.state.zoom)?.title
            ?? model.zoomText(model.referenceIndex, viewport: model.paneViewport)
    }

    private var zoomMenu: some View {
        Menu {
            Section("Zoom (image A)") {
                ForEach(CompareZoomPreset.allCases) { preset in
                    Toggle(preset.title, isOn: Binding(
                        get: { CompareZoomPreset.matching(model.state.zoom) == preset },
                        set: { _ in
                            withAnimation(.easeInOut(duration: 0.15)) {
                                model.applyPreset(preset, viewport: model.paneViewport)
                            }
                        }
                    ))
                }
            }
            Section("Framing") {
                Picker("Framing", selection: $model.state.framing) {
                    ForEach(CompareFraming.allCases) { framing in
                        Text(framing.title).tag(framing)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if model.state.mode == .wipe, model.items.count > 2 {
                Section("Wipe") {
                    wipePicker("A")
                    wipePicker("B")
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(zoomLabel)
                    .font(.appSans(13, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.appPrimaryText)
                Image(systemName: "chevron.down")
                    .font(.appIcon(9, weight: .bold))
                    .foregroundStyle(Color.appSecondaryText)
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(Capsule().fill(Color.appPill))
            .overlay(Capsule().strokeBorder(Color.appLine, lineWidth: 1))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Zoom (image A), framing\(model.state.mode == .wipe ? " and the wipe's A / B" : "")")
        .accessibilityLabel("Zoom")
        .accessibilityValue(zoomLabel)
    }

    private func wipePicker(_ side: String) -> some View {
        let isA = side == "A"
        return Picker("Image \(side)", selection: Binding(
            get: { isA ? model.state.wipeA : model.state.wipeB },
            set: { value in
                if isA { model.state.wipeA = value } else { model.state.wipeB = value }
                if model.state.wipeA == model.state.wipeB {
                    // Picking the other side's file swaps the two.
                    let other = model.items.indices.first { $0 != value } ?? 0
                    if isA { model.state.wipeB = other } else { model.state.wipeA = other }
                }
            }
        )) {
            ForEach(model.items.indices, id: \.self) { index in
                Text(model.items[index].name).tag(index)
            }
        }
        .pickerStyle(.menu)
    }
}

/// A compact pill of segments for a page header; the chosen one is white.
struct ComparePill<Option: Hashable>: View {
    let options: [Option]
    let selected: Option
    let title: (Option) -> String
    let onSelect: (Option) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let chosen = option == selected
                Button { onSelect(option) } label: {
                    Text(title(option))
                        .font(.appSans(12, .semibold))
                        .lineLimit(1)
                        .foregroundStyle(chosen ? Color.appChosenInk : Color.appSecondaryText)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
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
        .fixedSize()
        .accessibilityElement(children: .contain)
    }
}

/// The Similar Images page's group in the synced compare (the header's
/// Compare toggle): up to four files at a time — the page containing the
/// focused card, so ←/→ move through a larger group.
struct SimilarGroupCompareView: View {
    @Environment(ExplorerViewModel.self) private var vm
    let set: SimilarSet

    @State private var model: CompareCanvasModel?

    private var window: (paths: [String], start: Int) {
        CompareEligibility.window(of: set.paths, containing: vm.similarImages.focusedPath)
    }

    var body: some View {
        let window = window
        VStack(spacing: 0) {
            HStack(spacing: AppSpacing.md) {
                if let model {
                    CompareToolbar(model: model)
                }
                if set.paths.count > CompareEligibility.maximumCount {
                    Text("Files \(window.start + 1)–\(window.start + window.paths.count) of \(set.paths.count) · ← → move on")
                        .font(.appCaption)
                        .foregroundStyle(Color.appMuted)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, AppSpacing.xl)
            .padding(.vertical, AppSpacing.sm)
            Divider().background(Color.appBorder)
            if let model, model.paths == window.paths {
                CompareCanvasView(model: model)
                    .padding(12)
            } else {
                Color.appCanvasBackground
            }
        }
        .task(id: window.paths) {
            guard window.paths.count >= CompareEligibility.minimumCount else {
                model = nil
                return
            }
            if model?.paths != window.paths {
                let previous = model
                let next = CompareCanvasModel(paths: window.paths)
                if let previous {
                    // Keep the mode and framing when paging through a group.
                    next.state.mode = previous.state.mode
                    next.state.framing = previous.state.framing
                    next.state.wipeOrientation = previous.state.wipeOrientation
                    previous.cancelLoads()
                }
                model = next
            }
        }
        .onDisappear { model?.cancelLoads() }
    }
}

/// The Similar Images group header's "Compare" toggle: synced compare
/// (zoom / pan / wipe) instead of the side-by-side cards.
struct SimilarCompareToggle: View {
    @Bindable private var viewing = ViewingController.shared

    var body: some View {
        Button {
            viewing.similarPageCompare.toggle()
        } label: {
            Label("Compare", systemImage: "rectangle.split.2x1")
                .font(.appCaption)
        }
        .buttonStyle(AppLabeledButtonStyle(
            height: 24,
            horizontalPadding: AppSpacing.md,
            restingForeground: viewing.similarPageCompare ? Color.appAccent : nil
        ))
        .help(viewing.similarPageCompare
            ? "Back to the cards"
            : "Compare these files with synced zoom and pan, or an A/B wipe")
        .accessibilityLabel("Compare")
        .accessibilityValue(viewing.similarPageCompare ? "On" : "Off")
    }
}
