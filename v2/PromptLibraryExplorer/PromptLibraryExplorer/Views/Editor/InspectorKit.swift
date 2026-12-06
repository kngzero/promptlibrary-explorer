import SwiftUI

// MARK: - Inspector kit (Edit Image, Trim)
//
// The task pages' right-hand inspectors share one layout: no boxes; a tool pill on
// top, then sections divided by 1pt `line` rules, each with a collapsible header
// (chevron); then, pinned at the bottom, a rule, a short note and the Cancel /
// primary buttons. The page itself sits on the ground: a header row, the stage
// (`taskStage`) and the inspector as its own panel, 12 pt apart.

/// A collapsible inspector section: a rule above, a chevron header, its controls.
struct InspectorSection<Content: View, Trailing: View>: View {
    let title: String
    var showsRule = true
    /// Oswald uppercase header (the .aoe window); the task pages use Montserrat.
    var displayHeader = false
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content
    @State private var isExpanded: Bool

    init(_ title: String, showsRule: Bool = true, displayHeader: Bool = false, initiallyExpanded: Bool = true, @ViewBuilder trailing: @escaping () -> Trailing, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.showsRule = showsRule
        self.displayHeader = displayHeader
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
                        .font(.appIcon(displayHeader ? 10 : 8, weight: .heavy))
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        .foregroundStyle(Color.appMuted)
                        .frame(width: displayHeader ? 12 : 9)
                    if displayHeader {
                        Text(title.uppercased())
                            .font(.appDisplay(13))
                            .tracking(0.8)
                            .foregroundStyle(Color.appPrimaryText)
                    } else {
                        Text(title)
                            .font(.appSans(12, .bold))
                            .foregroundStyle(Color.appPrimaryText)
                    }
                    Spacer(minLength: AppSpacing.sm)
                    trailing()
                }
                .frame(height: 28)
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
        // A section without a rule is the first: it starts flush with the top.
        .padding(.top, showsRule ? 16 : 0)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            if showsRule { Rectangle().fill(Color.appLine).frame(height: 1) }
        }
    }
}

extension InspectorSection where Trailing == EmptyView {
    init(_ title: String, showsRule: Bool = true, displayHeader: Bool = false, initiallyExpanded: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.init(title, showsRule: showsRule, displayHeader: displayHeader, initiallyExpanded: initiallyExpanded, trailing: { EmptyView() }, content: content)
    }
}

/// The header's value at the right ("2.4 s", "+1.5°").
struct InspectorHeaderValue: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.appSans(12, .semibold))
            .monospacedDigit()
            .foregroundStyle(Color.appMuted)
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
                        .font(.appSans(13, .semibold))
                        .lineLimit(1)
                        .foregroundStyle(chosen ? Color.appChosenInk : Color.appSecondaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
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

/// A pill button on the `pill` fill ("Reset Crop", "Set In"); `filled` is the white primary.
struct InspectorChipButtonStyle: ButtonStyle {
    var filled = false
    var height: CGFloat = 40
    var fullWidth = false
    var horizontalPadding: CGFloat = 14
    /// The page's main action (Open in Stack): 14 pt bold.
    var prominent = false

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
                .font(style.prominent ? .appSans(14, .bold) : .appSans(13, .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(style.filled ? Color.appChosenInk : Color.appPrimaryText)
                .padding(.horizontal, style.horizontalPadding)
                .frame(maxWidth: style.fullWidth ? .infinity : nil)
                .frame(height: style.height)
                .background(
                    Capsule().fill(style.filled
                        ? Color.appChosen.opacity(configuration.isPressed ? 0.85 : 1)
                        : Color.appPill)
                )
                .overlay(
                    Capsule().fill(style.filled
                        ? Color.clear
                        : Color.appPrimaryText.opacity(configuration.isPressed ? 0.12 : (isHovering ? 0.06 : 0)))
                )
                .overlay(Capsule().strokeBorder(style.filled ? Color.clear : Color.appLine, lineWidth: 1))
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { isHovering = $0 }
        }
    }
}

/// A round icon button on the `pill` fill (Undo / Redo, Rotate & Flip). `active` fills it white.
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
                .foregroundStyle(style.active ? Color.appChosenInk : Color.appPrimaryText)
                .frame(width: style.diameter, height: style.diameter)
                .background(Circle().fill(style.active ? Color.appChosen : Color.appPill))
                .overlay(
                    Circle().fill(style.active
                        ? Color.clear
                        : Color.appPrimaryText.opacity(configuration.isPressed ? 0.12 : (isHovering ? 0.06 : 0)))
                )
                .overlay(Circle().strokeBorder(style.active ? Color.clear : Color.appLine, lineWidth: 1))
                .contentShape(Circle())
                .opacity(isEnabled ? 1 : 0.35)
                .onHover { isHovering = $0 }
        }
    }
}

/// A labelled slider: name and value on one line, the track below with room
/// around it. `title` nil shows the track alone (its value sits in the section
/// header). Double-click the value or the track to reset.
struct InspectorSliderRow: View {
    let title: String?
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// A tick at zero, for adjustments that go both ways.
    var showsCentreTick = true
    var onEditingChanged: (Bool) -> Void = { _ in }
    var onReset: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack {
                    Text(title)
                        .font(.appSans(12, .semibold))
                        .foregroundStyle(Color.appPrimaryText)
                    Spacer()
                    Text(valueText)
                        .font(.appSans(12, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.appMuted)
                        .onTapGesture(count: 2) { onReset?() }
                        .help(onReset == nil ? "" : "Double-click to reset")
                }
            }
            InspectorTrackSlider(
                value: $value,
                range: range,
                showsCentreTick: showsCentreTick && range.contains(0) && range.lowerBound < 0,
                onEditingChanged: onEditingChanged,
                onReset: onReset
            )
            .padding(.vertical, 12)
            .padding(.horizontal, 4)
            .accessibilityLabel(title ?? "Value")
            .accessibilityValue(valueText)
        }
    }
}

/// The design's slider: a 4 pt track, a tick at zero, a 14 pt knob. Drag
/// anywhere on it; VoiceOver adjusts in 1% steps.
struct InspectorTrackSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var showsCentreTick = false
    var onEditingChanged: (Bool) -> Void = { _ in }
    var onReset: (() -> Void)?
    @State private var isDragging = false

    private static let knob: CGFloat = 14
    private var span: Double { range.upperBound - range.lowerBound }

    private func fraction(of v: Double) -> CGFloat {
        span > 0 ? CGFloat((min(max(v, range.lowerBound), range.upperBound) - range.lowerBound) / span) : 0
    }

    var body: some View {
        GeometryReader { geo in
            let travel = max(1, geo.size.width - Self.knob)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.appRaise2)
                    .frame(height: 4)
                if showsCentreTick {
                    Rectangle()
                        .fill(Color.appMuted.opacity(0.55))
                        .frame(width: 1, height: 10)
                        .offset(x: Self.knob / 2 + travel * fraction(of: 0) - 0.5)
                }
                Circle()
                    .fill(Color.appSecondaryText)
                    .frame(width: Self.knob, height: Self.knob)
                    .offset(x: travel * fraction(of: value))
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !isDragging { isDragging = true; onEditingChanged(true) }
                        let t = min(max((drag.location.x - Self.knob / 2) / travel, 0), 1)
                        value = range.lowerBound + Double(t) * span
                    }
                    .onEnded { _ in
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { onReset?() })
        }
        .frame(height: Self.knob)
        .accessibilityElement()
        .accessibilityAddTraits(.allowsDirectInteraction)
        .accessibilityAdjustableAction { direction in
            let step = span / 100
            onEditingChanged(true)
            switch direction {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            @unknown default: break
            }
            onEditingChanged(false)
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
                .font(.appCaption)
                .foregroundStyle(Color.appMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: AppSpacing.sm) {
                // Esc is owned by the key monitor (no key equivalents here).
                Button("Cancel", action: onCancel)
                    .buttonStyle(InspectorChipButtonStyle(height: 44, fullWidth: true))
                    .help(cancelHelp)
                primary()
            }
        }
    }
}

/// The task pages' header (Edit Image, Trim): the tool's glyph, its name in
/// Oswald capitals, the file's name, then the page's own round buttons.
struct TaskPageHeader<Trailing: View>: View {
    let systemImage: String
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.appIcon(16, weight: .medium))
                .foregroundStyle(Color.appPrimaryText)
                .accessibilityHidden(true)
            Text(title.uppercased())
                .font(.appDisplay(22))
                .foregroundStyle(Color.appPrimaryText)
                .accessibilityAddTraits(.isHeader)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.appSans(12))
                    .foregroundStyle(Color.appMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: AppSpacing.lg)
            trailing()
        }
        .frame(minHeight: 34)
    }
}

extension TaskPageHeader where Trailing == EmptyView {
    init(systemImage: String, title: String, subtitle: String) {
        self.init(systemImage: systemImage, title: title, subtitle: subtitle, trailing: { EmptyView() })
    }
}

extension View {
    /// The task pages' stage: the `ground` with a hairline, rounded 14.
    func taskStage() -> some View {
        self
            .background(Color.appGround, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.appLine, lineWidth: 1))
    }
}
