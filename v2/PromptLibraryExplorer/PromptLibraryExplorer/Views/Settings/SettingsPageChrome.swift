import SwiftUI

/// Title header plus scrolling body shared by every settings page, so a new
/// page only has to supply its cards.
struct SettingsPageScaffold<Content: View>: View {
    let page: SettingsPage
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                // v2 display title: uppercase Oswald.
                Text(page.title)
                    .font(.appDisplay(24))
                    .textCase(.uppercase)
                    .foregroundStyle(Color.appPrimaryText)

                Text(page.summary)
                    .font(.appBody)
                    .foregroundStyle(Color.appMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, AppSpacing.xxl)
            .padding(.top, 22)
            .padding(.bottom, 12)

            ScrollView {
                // Sections draw the rule above themselves (SettingsCard); a
                // last rule closes the page, as in the main window's inspectors.
                VStack(alignment: .leading, spacing: 0) {
                    content
                    Rectangle()
                        .fill(Color.appLine)
                        .frame(height: 1)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: 620, alignment: .leading)
                // Plain buttons on every page: outlined pills, as in the main window.
                .buttonStyle(AppLabeledButtonStyle(height: 32))
                .padding(.horizontal, AppSpacing.xxl)
                .padding(.top, 6)
                .padding(.bottom, AppSpacing.xxl)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.appBackground)
    }
}

/// One settings section, in the main window's inspector style: no box, a
/// hairline rule above, and (when titled) an uppercase header with a chevron
/// that folds the section. Folded sections are remembered per title.
struct SettingsCard<Content: View>: View {
    var title: String?
    var icon: String?
    @ViewBuilder var content: Content
    @AppStorage private var isFolded: Bool

    init(title: String? = nil, icon: String? = nil, cornerRadius: CGFloat = 0, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
        _isFolded = AppStorage(wrappedValue: false, "settings.section.folded.\(title ?? "")")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                SettingsSectionHeader(title: title, isExpanded: !isFolded) {
                    withAnimation(.easeInOut(duration: 0.18)) { isFolded.toggle() }
                }
            }

            if title == nil || !isFolded {
                content
                    .transition(.opacity)
            }
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.appLine)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
    }
}

/// Chevron + Oswald uppercase title; the whole row folds the section.
struct SettingsSectionHeader: View {
    let title: String
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.down")
                    .font(.appIcon(10, weight: .bold))
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
                    .frame(width: 12)
                Text(title)
                    .font(.appDisplay(13))
                    .tracking(0.8)
                    .textCase(.uppercase)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.appPrimaryText)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isHeader)
    }
}

/// v2 eyebrow: 10pt bold, wide tracking, uppercase, `ink-3`.
struct SettingsEyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.appEyebrow)
            .tracking(2)
            .textCase(.uppercase)
            .foregroundStyle(Color.appMuted)
            .accessibilityAddTraits(.isHeader)
    }
}

/// v2 switch: 44×26 pill. On is white with a dark knob (selected = white, as
/// in the main window); off is `raise-2` with a light knob.
struct AppSwitch: View {
    @Binding var isOn: Bool
    let label: String

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { isOn.toggle() }
        } label: {
            Capsule()
                .fill(isOn ? Color.appChosen : Color.appRaise2)
                .frame(width: 44, height: 26)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(isOn ? Color.appChosenInk : Color.appSecondaryText)
                        .frame(width: 20, height: 20)
                        .padding(3)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// Label / qualifier / value row, for read-only figures like cache usage.
struct SettingsStatRow: View {
    let label: String
    let detail: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.appIcon(14, weight: .medium))
                .foregroundStyle(Color.appPrimaryText)

            Text(detail)
                .font(.appCallout)
                .foregroundStyle(Color.appMuted)

            Spacer(minLength: 8)

            Text(value)
                .font(.appTitle.monospacedDigit())
                .foregroundStyle(Color.appPrimaryText)
        }
    }
}

/// Checkbox plus optional sub-line, for a single boolean preference.
///
/// The checkbox is drawn rather than using `.toggleStyle(.checkbox)`, because
/// AppKit fills a native checkbox with the *system* control accent and ignores
/// `.tint` — which would put stock blue in the middle of a branded page.
struct SettingsToggleRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    // v2: label and description on the left, a switch on the right.
    var body: some View {
        HStack(alignment: .center, spacing: AppSpacing.xl) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.appSans(13, .semibold))
                    .foregroundStyle(Color.appPrimaryText)
                if let detail {
                    Text(detail)
                        .font(.appCallout)
                        .foregroundStyle(Color.appMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { isOn.toggle() } }

            AppSwitch(isOn: $isOn, label: title)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A vertical list of mutually exclusive options, each with its own explanation.
/// Radio buttons rather than a popup so the trade-offs stay visible.
struct SettingsChoiceRow<Option: Identifiable & Equatable>: View {
    let options: [Option]
    let title: (Option) -> String
    let explanation: (Option) -> String
    @Binding var selection: Option

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(options) { option in
                Button {
                    selection = option
                } label: {
                    HStack(alignment: .top, spacing: AppSpacing.md) {
                        Image(systemName: option == selection ? "largecircle.fill.circle" : "circle")
                            .font(.appBody)
                            .foregroundStyle(option == selection ? Color.appPrimaryText : Color.appMuted)

                        VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                            Text(title(option))
                                .font(.appIcon(13, weight: .medium))
                                .foregroundStyle(Color.appPrimaryText)

                            Text(explanation(option))
                                .font(.appCallout)
                                .foregroundStyle(Color.appMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Explanatory copy in the muted body style used throughout the pages.
struct SettingsFootnote: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.appBody)
            .foregroundStyle(Color.appMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Filled action button used for the destructive and primary settings actions.
/// Thin wrapper over `AppPrimaryButtonStyle` so settings share the app-wide
/// primary treatment (including the readable disabled state).
struct SettingsFilledButton: View {
    let title: String
    /// nil = the primary white button; pass a colour for destructive actions.
    var tint: Color? = nil
    var isBusy = false
    var isEnabled = true
    let action: () async -> Void

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            HStack(spacing: AppSpacing.md) {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(tint == nil ? Color.appChosenInk : Color.white)
                }
                Text(title)
            }
        }
        .buttonStyle(
            AppPrimaryButtonStyle(
                tint: tint ?? .appChosen,
                foreground: tint == nil ? .appChosenInk : .white,
                font: .appTitle,
                horizontalPadding: AppSpacing.xl,
                verticalPadding: 11,
                cornerRadius: 999
            )
        )
        .disabled(!isEnabled || isBusy)
    }
}

/// Icon + heading + description + action, for a page's headline operations.
struct SettingsActionCard<Extra: View>: View {
    let title: String
    let description: String
    let icon: String
    let accent: Color
    let buttonTitle: String
    var isBusy = false
    var isEnabled = true
    let action: () async -> Void
    @ViewBuilder var extraContent: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xl) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: icon)
                    .font(.appIcon(17, weight: .semibold))
                    .foregroundStyle(isDestructive ? accent : Color.appPrimaryText)
                    .frame(width: 44, height: 44)
                    .overlay(Circle().strokeBorder(Color.appLine, lineWidth: 1))

                VStack(alignment: .leading, spacing: AppSpacing.sm) {
                    Text(title)
                        .font(.appIcon(17, weight: .semibold))
                        .foregroundStyle(Color.appPrimaryText)

                    Text(description)
                        .font(.appIcon(14))
                        .foregroundStyle(Color.appMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            extraContent

            HStack(spacing: AppSpacing.lg) {
                SettingsFilledButton(
                    title: buttonTitle,
                    tint: isDestructive ? accent : nil,
                    isBusy: isBusy,
                    isEnabled: isEnabled,
                    action: action
                )

                if isBusy {
                    Text("Processing…")
                        .font(.appIcon(13, weight: .medium))
                        .foregroundStyle(Color.appMuted)
                }
            }
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.appLine)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    /// Red-ish accents mark destructive actions; their button keeps the colour.
    private var isDestructive: Bool { accent == .appError }
}

extension SettingsActionCard where Extra == EmptyView {
    init(
        title: String,
        description: String,
        icon: String,
        accent: Color,
        buttonTitle: String,
        isBusy: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () async -> Void
    ) {
        self.init(
            title: title,
            description: description,
            icon: icon,
            accent: accent,
            buttonTitle: buttonTitle,
            isBusy: isBusy,
            isEnabled: isEnabled,
            action: action,
            extraContent: { EmptyView() }
        )
    }
}

/// Inline outcome message for an action that just ran on this page.
struct SettingsResultBanner: View {
    let message: String
    let tone: ToastType

    var body: some View {
        HStack(alignment: .top, spacing: AppSpacing.lg) {
            Image(systemName: icon)
                .font(.appIcon(15, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 18)

            Text(message)
                .font(.appIcon(14, weight: .medium))
                .foregroundStyle(Color.appPrimaryText)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(AppSpacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: AppRadius.xl)
                .fill(color.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppRadius.xl)
                .strokeBorder(color.opacity(0.35), lineWidth: 1)
        )
    }

    private var color: Color {
        switch tone {
        case .success: return Color.appSuccess
        case .error: return Color.appError
        case .info: return Color.appAccent
        }
    }

    private var icon: String {
        switch tone {
        case .success: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }
}
