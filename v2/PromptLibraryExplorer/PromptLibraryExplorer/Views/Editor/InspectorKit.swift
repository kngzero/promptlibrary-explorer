import SwiftUI

// MARK: - Inspector kit (Edit Image, Trim)
//
// The task pages' right-hand inspectors share one layout: no boxes; a tool pill on
// top, then sections divided by 1pt `line` rules, each with a collapsible header
// (chevron); then, pinned at the bottom, a rule, a short note and the Cancel /
// primary buttons.

/// A collapsible inspector section: a rule above, a chevron header, its controls.
struct InspectorSection<Content: View, Trailing: View>: View {
    let title: String
    var showsRule = true
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content
    @State private var isExpanded: Bool

    init(_ title: String, showsRule: Bool = true, initiallyExpanded: Bool = true, @ViewBuilder trailing: @escaping () -> Trailing, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.showsRule = showsRule
        self.trailing = trailing
        self.content = content
        _isExpanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: "chevron.down")
                        .font(.appIcon(10, weight: .bold))
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        .foregroundStyle(Color.appMuted)
                        .frame(width: 12)
                    Text(title.uppercased())
                        .font(.appDisplay(13))
                        .tracking(0.8)
                        .foregroundStyle(Color.appPrimaryText)
                    Spacer(minLength: AppSpacing.sm)
                    trailing()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint(isExpanded ? "Collapse the section" : "Expand the section")

            if isExpanded {
                content()
                    .transition(.opacity)
            }
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            if showsRule { Rectangle().fill(Color.appLine).frame(height: 1) }
        }
    }
}

extension InspectorSection where Trailing == EmptyView {
    init(_ title: String, showsRule: Bool = true, initiallyExpanded: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.init(title, showsRule: showsRule, initiallyExpanded: initiallyExpanded, trailing: { EmptyView() }, content: content)
    }
}

/// The header's value at the right ("2.4 s", "+1.5°").
struct InspectorHeaderValue: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.appMono)
            .foregroundStyle(Color.appSecondaryText)
    }
}

/// A full-width pill of equal segments; the chosen one is solid white (`chosen`).
struct InspectorPill<Option: Hashable>: View {
    let options: [Option]
    let selected: Option?
    let onSelect: (Option) -> Void
    let title: (Option) -> String
    var isEnabled: (Option) -> Bool = { _ in true }
    var accessibilityLabel: String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let chosen = option == selected
                Button {
                    onSelect(option)
                } label: {
                    Text(title(option))
                        .font(.appSans(12, .semibold))
                        .lineLimit(1)
                        .foregroundStyle(chosen ? Color.appChosenInk : Color.appSecondaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background(Capsule().fill(chosen ? Color.appChosen : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled(option))
                .opacity(isEnabled(option) ? 1 : 0.4)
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

/// An outlined pill button ("Reset Crop", "Set In"); `filled` is the white primary.
struct InspectorChipButtonStyle: ButtonStyle {
    var filled = false
    var height: CGFloat = 32
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        Surface(configuration: configuration, style: self)
    }

    private struct Surface: View {
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false
        let configuration: Configuration
        let style: InspectorChipButtonStyle

        var body: some View {
            configuration.label
                .font(.appSans(12, .semibold))
                .foregroundStyle(style.filled ? Color.appChosenInk : Color.appPrimaryText)
                .padding(.horizontal, 14)
                .frame(maxWidth: style.fullWidth ? .infinity : nil)
                .frame(height: style.height)
                .background(
                    Capsule().fill(style.filled
                        ? Color.appChosen.opacity(configuration.isPressed ? 0.85 : 1)
                        : Color.appPrimaryText.opacity(configuration.isPressed ? 0.12 : (isHovering ? 0.06 : 0)))
                )
                .overlay(Capsule().strokeBorder(style.filled ? Color.clear : Color.appBorder, lineWidth: 1))
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { isHovering = $0 }
        }
    }
}

/// A round outlined icon button (Undo / Redo, Rotate & Flip). `active` fills it white.
struct InspectorRoundButtonStyle: ButtonStyle {
    var diameter: CGFloat = 32
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        Surface(configuration: configuration, style: self)
    }

    private struct Surface: View {
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false
        let configuration: Configuration
        let style: InspectorRoundButtonStyle

        var body: some View {
            configuration.label
                .foregroundStyle(style.active ? Color.appChosenInk : Color.appSecondaryText)
                .frame(width: style.diameter, height: style.diameter)
                .background(
                    Circle().fill(style.active
                        ? Color.appChosen
                        : Color.appPrimaryText.opacity(configuration.isPressed ? 0.12 : (isHovering ? 0.06 : 0)))
                )
                .overlay(Circle().strokeBorder(style.active ? Color.clear : Color.appBorder, lineWidth: 1))
                .contentShape(Circle())
                .opacity(isEnabled ? 1 : 0.35)
                .onHover { isHovering = $0 }
        }
    }
}

/// A labelled slider: name and value on one line, the slider below with room
/// around it. Double-click the value to reset.
struct InspectorSliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var onEditingChanged: (Bool) -> Void = { _ in }
    var onReset: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xxs) {
            HStack {
                Text(title)
                    .font(.appCallout)
                    .foregroundStyle(Color.appPrimaryText)
                Spacer()
                Text(valueText)
                    .font(.appMono)
                    .foregroundStyle(Color.appSecondaryText)
                    .onTapGesture(count: 2) { onReset?() }
                    .help(onReset == nil ? "" : "Double-click to reset")
            }
            Slider(value: $value, in: range, onEditingChanged: onEditingChanged)
                .controlSize(.small)
                .tint(Color.appPrimaryText)
                .padding(.vertical, 12)
                .padding(.horizontal, 4)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)
        }
    }
}

/// The inspector's foot: a rule, a note, then Cancel and the primary action.
struct InspectorFooter<Primary: View>: View {
    let note: String
    let cancelHelp: String
    let onCancel: () -> Void
    @ViewBuilder var primary: () -> Primary

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle().fill(Color.appLine).frame(height: 1)
            Text(note)
                .font(.appFootnote)
                .foregroundStyle(Color.appMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: AppSpacing.sm) {
                // Esc is owned by the key monitor (no key equivalents here).
                Button("Cancel", action: onCancel)
                    .buttonStyle(InspectorChipButtonStyle(height: 36, fullWidth: true))
                    .help(cancelHelp)
                primary()
            }
        }
    }
}
