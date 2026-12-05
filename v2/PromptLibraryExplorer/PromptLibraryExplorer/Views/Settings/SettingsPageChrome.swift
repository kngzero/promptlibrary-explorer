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
            .padding(.bottom, 18)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color.appBorder)
                    .frame(height: 1)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    content
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding(AppSpacing.xxl)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.appBackground)
    }
}

/// The rounded surface every settings block sits on: a v2 card (radius-panel,
/// `edge` border) headed by an eyebrow.
struct SettingsCard<Content: View>: View {
    var title: String?
    var icon: String?
    var cornerRadius: CGFloat = AppRadius.panel
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            if let title {
                SettingsEyebrow(title)
            }

            content
        }
        .padding(AppSpacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(Color.appSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(Color.appBorder, lineWidth: 1)
        )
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

/// v2 switch: 44×26 pill, `action` when on, `raise-2` when off, white knob.
struct AppSwitch: View {
    @Binding var isOn: Bool
    let label: String

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { isOn.toggle() }
        } label: {
            Capsule()
                .fill(isOn ? Color.appAction : Color.appRaise2)
                .frame(width: 44, height: 26)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(Color.white).frame(width: 20, height: 20).padding(3)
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
                            .foregroundStyle(option == selection ? Color.appAccent : Color.appMuted)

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
    var tint: Color = .appAction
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
                        .tint(Color.appPrimaryText)
                }
                Text(title)
            }
        }
        .buttonStyle(
            AppPrimaryButtonStyle(
                tint: tint,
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
                ZStack {
                    RoundedRectangle(cornerRadius: AppRadius.lg)
                        .fill(accent.opacity(0.14))
                    Image(systemName: icon)
                        .font(.appLargeTitle)
                        .foregroundStyle(accent)
                }
                .frame(width: 46, height: 46)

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
                    tint: accent,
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
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: AppRadius.xxl)
                .fill(Color.appSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppRadius.xxl)
                .strokeBorder(Color.appBorder, lineWidth: 1)
        )
    }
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
