import SwiftUI

/// The editor's right-hand inspector: the Crop & Rotate / Adjust pill, the current
/// tool's sections (a rule above each, each collapsible), then Cancel / Done.
/// Compare and Revert to Original live in the page header.
struct EditorInspectorView: View {
    @Environment(ExplorerViewModel.self) private var vm
    @Bindable var session: EditorSession

    private var isUnavailable: Bool { session.isLoading || session.loadError != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorPill(
                options: EditorTool.allCases,
                selected: session.tool,
                onSelect: { session.tool = $0 },
                title: \.title,
                accessibilityLabel: "Editing tool"
            )
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch session.tool {
                    case .crop: cropControls
                    case .adjust: adjustControls
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .disabled(isUnavailable)
            .padding(.bottom, 4)

            InspectorFooter(
                note: "Done saves an editing recipe. The file on disk never changes.",
                cancelHelp: "Close without saving (Esc)",
                onCancel: { vm.requestCancelEditor() }
            ) {
                Button("Done") { vm.closeEditor(save: true) }
                    .buttonStyle(InspectorChipButtonStyle(filled: true, height: 44, fullWidth: true))
                    .disabled(isUnavailable)
                    .help(session.isDirty ? "Save the edit (the file itself is never changed)" : "Back to the browser")
            }
        }
        .padding(18)
    }

    // MARK: Crop & Rotate

    @ViewBuilder
    private var cropControls: some View {
        InspectorSection("Aspect") {
            Menu {
                Picker("Aspect Ratio", selection: Binding(
                    get: { session.recipe.aspect },
                    set: { session.setAspect($0) }
                )) {
                    ForEach(EditAspect.menuOrder) { aspect in
                        Text(aspect.menuTitle).tag(aspect)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Text(aspectTitle)
                        .font(.appSans(13, .semibold))
                        .foregroundStyle(Color.appPrimaryText)
                        .lineLimit(1)
                    Spacer(minLength: AppSpacing.sm)
                    Image(systemName: "chevron.down")
                        .font(.appIcon(10, weight: .bold))
                        .foregroundStyle(Color.appSecondaryText)
                }
                .padding(.leading, 14)
                .padding(.trailing, 14)
                .frame(height: 40)
                .background(Capsule().fill(Color.appPill))
                .overlay(Capsule().strokeBorder(Color.appLine, lineWidth: 1))
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Aspect ratio")
            .accessibilityValue(aspectTitle)

            HStack(spacing: AppSpacing.sm) {
                AspectNumberField(label: "W", value: session.aspectNumbers.width) { width in
                    session.setCustomAspect(EditAspectRatio(width: width, height: session.aspectNumbers.height))
                }
                Button { session.swapAspect() } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.appIcon(13, weight: .semibold))
                }
                .buttonStyle(InspectorRoundButtonStyle(diameter: 36))
                .disabled(session.recipe.aspect == .square)
                .help("Flip aspect ratio (W ↔ H)")
                .accessibilityLabel("Swap width and height")
                AspectNumberField(label: "H", value: session.aspectNumbers.height) { height in
                    session.setCustomAspect(EditAspectRatio(width: session.aspectNumbers.width, height: height))
                }
                Button { session.toggleAspectLock() } label: {
                    Image(systemName: session.isAspectLocked ? "lock.fill" : "lock.open")
                        .font(.appIcon(13, weight: .semibold))
                }
                .buttonStyle(InspectorRoundButtonStyle(diameter: 36, active: session.isAspectLocked))
                .help(session.isAspectLocked ? "Aspect ratio locked: click to unlock" : "Aspect ratio free: click to lock the crop's shape")
                .accessibilityLabel("Lock aspect ratio")
                .accessibilityValue(session.isAspectLocked ? "Locked" : "Unlocked")
            }

            Button {
                session.resetCrop()
            } label: {
                Label("Reset Crop", systemImage: "crop")
            }
            .buttonStyle(InspectorChipButtonStyle(fullWidth: true))
            .help("The largest crop of this ratio")
        }

        InspectorSection("Straighten", trailing: {
            InspectorHeaderValue(text: String(format: "%.1f°", session.recipe.straighten))
        }) {
            InspectorSliderRow(
                title: nil,
                valueText: String(format: "%+.1f°", session.recipe.straighten),
                value: Binding(
                    get: { session.recipe.straighten },
                    set: { session.setStraighten($0) }
                ),
                range: EditRecipe.straightenRange,
                showsCentreTick: false,
                onEditingChanged: { editing in
                    if editing { session.beginInteraction() } else { session.endInteraction() }
                },
                onReset: { session.setStraightenDiscrete(0) }
            )
        }

        InspectorSection("Rotate & Flip") {
            HStack(spacing: 0) {
                circleButton("rotate.left", help: "Rotate left 90°", label: "Rotate left") { session.rotate(clockwise: false) }
                Spacer(minLength: 0)
                circleButton("rotate.right", help: "Rotate right 90°", label: "Rotate right") { session.rotate(clockwise: true) }
                Spacer(minLength: 0)
                circleButton("arrow.left.and.right.righttriangle.left.righttriangle.right", help: "Flip horizontal", label: "Flip horizontal", active: session.recipe.flipHorizontal) {
                    session.flip(horizontal: true)
                }
                Spacer(minLength: 0)
                circleButton("arrow.up.and.down.righttriangle.up.righttriangle.down", help: "Flip vertical", label: "Flip vertical", active: session.recipe.flipVertical) {
                    session.flip(horizontal: false)
                }
            }
        }
    }

    // MARK: Adjust

    @ViewBuilder
    private var adjustControls: some View {
        InspectorSection("Light") {
            adjustSlider("Exposure", value: \.exposure, range: EditRecipe.exposureRange, format: "%+.2f EV")
            adjustSlider("Contrast", value: \.contrast, range: EditRecipe.unitRange, format: "%+.2f")
        }
        InspectorSection("Colour") {
            adjustSlider("Saturation", value: \.saturation, range: EditRecipe.unitRange, format: "%+.2f")
            adjustSlider("Temperature", value: \.temperature, range: EditRecipe.unitRange, format: "%+.2f")
            Button {
                session.resetAdjustments()
            } label: {
                Label("Reset Adjustments", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(InspectorChipButtonStyle(fullWidth: true))
            .disabled(!session.recipe.hasAdjustments)
            .help("Set every adjustment back to zero")
        }
    }

    private func adjustSlider(_ title: String, value keyPath: WritableKeyPath<EditRecipe, Double>, range: ClosedRange<Double>, format: String) -> some View {
        InspectorSliderRow(
            title: title,
            valueText: String(format: format, session.recipe[keyPath: keyPath]),
            value: Binding(
                get: { session.recipe[keyPath: keyPath] },
                set: { newValue in session.interactiveChange { $0[keyPath: keyPath] = newValue } }
            ),
            range: range,
            onEditingChanged: { editing in
                if editing { session.beginInteraction() } else { session.endInteraction() }
            },
            onReset: { session.change { $0[keyPath: keyPath] = 0 } }
        )
    }

    // MARK: Pieces

    private var aspectTitle: String {
        if session.recipe.aspect == .custom {
            return "Custom \(AspectNumberField.format(session.aspectNumbers.width)):\(AspectNumberField.format(session.aspectNumbers.height))"
        }
        return session.recipe.aspect.menuTitle
    }

    private func circleButton(_ systemName: String, help: String, label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.appIcon(15, weight: .medium))
        }
        .buttonStyle(InspectorRoundButtonStyle(diameter: 44, active: active))
        .help(help)
        .accessibilityLabel(label)
        .accessibilityValue(active ? "On" : "")
    }
}

/// "W [ 4 ]": a small number field that commits on Return or when it loses focus.
struct AspectNumberField: View {
    let label: String
    let value: Double
    let onCommit: (Double) -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool

    static func format(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.2f", value)
    }

    var body: some View {
        HStack(spacing: AppSpacing.xs) {
            Text(label)
                .font(.appSans(11, .bold))
                .foregroundStyle(Color.appMuted)
            TextField(label, text: $text)
                .textFieldStyle(.plain)
                .font(.appSans(13, .semibold))
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .focused($isFocused)
                .onSubmit(commit)
                .accessibilityLabel(label == "W" ? "Aspect width" : "Aspect height")
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .frame(maxWidth: .infinity)
        .background(Capsule().fill(Color.appPill))
        .overlay(Capsule().strokeBorder(isFocused ? Color.appPrimaryText.opacity(0.5) : Color.appLine, lineWidth: 1))
        .onAppear { text = Self.format(value) }
        .onChange(of: value) { _, newValue in
            if !isFocused { text = Self.format(newValue) }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
    }

    private func commit() {
        let cleaned = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let number = Double(cleaned), number.isFinite, number > 0 else {
            text = Self.format(value)
            return
        }
        if abs(number - value) > 1e-9 { onCommit(number) }
        text = Self.format(number)
    }
}
