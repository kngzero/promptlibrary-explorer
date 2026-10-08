import SwiftUI

// MARK: - Sign-in window

/// The window behind the sidebar's Sign In… row, laid out like the login screen
/// on app.artofficial.world: the Art Official mark, "Log in", Google, then email.
/// Closes itself once signed in.
struct ArtOfficialSignInWindow: View {
    static let windowID = "art-official-sign-in"

    @Bindable private var account = ArtOfficialAccount.shared
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        ArtOfficialSignInForm(account: account, showsBranding: true)
            .padding(.horizontal, 36)
            .padding(.top, 28)
            .padding(.bottom, 28)
            .frame(width: 420)
            .fixedSize(horizontal: false, vertical: true)
            .background(Color.appBackground)
            .onChange(of: account.isSignedIn) { _, signedIn in
                if signedIn { dismissWindow(id: Self.windowID) }
            }
    }
}

// MARK: - Form

/// The sign-in form, shared by the sign-in window (with the mark and heading)
/// and Settings ▸ Art Official (inside its card). "Reset it" switches to the
/// password-reset form, as on the website; account creation opens the website.
struct ArtOfficialSignInForm: View {
    let account: ArtOfficialAccount
    var showsBranding = false

    private enum Mode { case logIn, resetPassword }

    @State private var mode = Mode.logIn
    @State private var email = ""
    @State private var password = ""
    @State private var showsPassword = false

    private var heading: String { mode == .logIn ? "Log in" : "Reset password" }
    private var subheading: String {
        mode == .logIn ? "Log in to your workspace." : "Enter your email and we’ll send reset instructions."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsBranding {
                ArtOfficialMark()
                    .frame(height: 40)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, AppSpacing.xxl)

                Text(heading)
                    .font(.appIcon(30, weight: .heavy))
                    .foregroundStyle(Color.appPrimaryText)
                Text(subheading)
                    .font(.appIcon(14))
                    .foregroundStyle(Color.appMuted)
                    .padding(.top, AppSpacing.sm)
                    .padding(.bottom, AppSpacing.xxl)
            } else if mode == .resetPassword {
                Text(subheading)
                    .font(.appCallout)
                    .foregroundStyle(Color.appMuted)
                    .padding(.bottom, AppSpacing.lg)
            }

            if mode == .logIn {
                googleButton
                orDivider
            }

            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                field(label: "Email") {
                    TextField("", text: $email, prompt: Text("Enter your email"))
                        .textContentType(.username)
                        .onSubmit(submit)
                }

                if mode == .logIn {
                    field(label: "Password") {
                        HStack(spacing: AppSpacing.sm) {
                            Group {
                                if showsPassword {
                                    TextField("", text: $password, prompt: Text("Your password"))
                                } else {
                                    SecureField("", text: $password, prompt: Text("Your password"))
                                }
                            }
                            .textContentType(.password)
                            .onSubmit(submit)

                            Button {
                                showsPassword.toggle()
                            } label: {
                                Image(systemName: showsPassword ? "eye.slash" : "eye")
                                    .font(.appIcon(14))
                                    .foregroundStyle(Color.appMuted)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(showsPassword ? "Hide Password" : "Show Password")
                            .accessibilityLabel(showsPassword ? "Hide Password" : "Show Password")
                        }
                    }
                }

                if let error = account.lastError {
                    message(error, icon: "exclamationmark.triangle.fill", tint: .appError)
                } else if let notice = account.lastNotice {
                    message(notice, icon: "envelope.fill", tint: .appSuccess)
                }

                primaryButton
            }

            footer
                .padding(.top, AppSpacing.xl)
        }
        .onChange(of: mode) { _, _ in
            account.lastError = nil
            account.lastNotice = nil
        }
    }

    // MARK: Parts

    private var googleButton: some View {
        Button {
            Task { await account.signInWithGoogle() }
        } label: {
            HStack(spacing: AppSpacing.lg) {
                GoogleGLogo()
                    .frame(width: 20, height: 20)
                Text("Continue with Google")
                    .font(.appIcon(15, weight: .semibold))
                    .foregroundStyle(Color.appPrimaryText)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(Color.appSurface, in: RoundedRectangle(cornerRadius: AppRadius.lg))
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.lg)
                    .strokeBorder(Color.appControlBorder, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: AppRadius.lg))
        }
        .buttonStyle(AppAdaptiveButtonStyle())
        .disabled(account.isWorking)
    }

    private var orDivider: some View {
        HStack(spacing: AppSpacing.lg) {
            Rectangle().fill(Color.appBorder).frame(height: 1)
            Text("OR")
                .font(.appIcon(11, weight: .medium))
                .tracking(1.5)
                .foregroundStyle(Color.appMuted)
            Rectangle().fill(Color.appBorder).frame(height: 1)
        }
        .padding(.vertical, AppSpacing.xl)
        .accessibilityHidden(true)
    }

    private func field<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Text(label)
                .font(.appIcon(12, weight: .semibold))
                .foregroundStyle(Color.appMuted)
            ArtOfficialFieldChrome { content() }
        }
    }

    private var primaryButton: some View {
        Button(action: submit) {
            HStack(spacing: AppSpacing.md) {
                if account.isWorking {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color.white)
                }
                Text(mode == .logIn ? "Continue with email" : "Send reset link")
                    .font(.appIcon(15, weight: .bold))
                Image(systemName: "arrow.right")
                    .font(.appIcon(13, weight: .bold))
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            // Stays accent-coloured while disabled (dimmed), like the website's button.
            .background(Color.appAccent, in: RoundedRectangle(cornerRadius: AppRadius.lg))
            .contentShape(RoundedRectangle(cornerRadius: AppRadius.lg))
        }
        .buttonStyle(ArtOfficialAccentButtonStyle())
        .shadow(color: Color.appAccent.opacity(canSubmit ? 0.35 : 0), radius: 12, y: 4)
        .disabled(!canSubmit || account.isWorking)
        .keyboardShortcut(.defaultAction)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            if mode == .logIn {
                footerLine("No account?", link: "Create one") {
                    NSWorkspace.shared.open(ArtOfficialConfig.webAppURL)
                }
                footerLine("Forgot your password?", link: "Reset it") { mode = .resetPassword }
            } else {
                Button("← Back to log in") { mode = .logIn }
                    .buttonStyle(.plain)
                    .font(.appIcon(13, weight: .medium))
                    .foregroundStyle(Color.appMuted)
            }

            if showsBranding {
                legal
                    .padding(.top, AppSpacing.lg)
            }
        }
    }

    private func footerLine(_ text: String, link: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: AppSpacing.xs) {
            Text(text)
                .foregroundStyle(Color.appMuted)
            Button(action: action) {
                Text(link)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.appPrimaryText)
            }
            .buttonStyle(.plain)
            .onHover { inside in
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .padding(.trailing, -AppSpacing.xs)
            Text(".")
                .foregroundStyle(Color.appMuted)
        }
        .font(.appIcon(13))
    }

    private var legal: some View {
        Text(Self.legalText)
            .font(.appIcon(12))
            .foregroundStyle(Color.appMuted)
            .tint(Color.appMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// "By continuing you agree to our Privacy Policy and Terms of Service." with
    /// both links underlined, as on the website.
    private static let legalText: AttributedString = {
        var text = (try? AttributedString(markdown: "By continuing you agree to our [Privacy Policy](\(ArtOfficialConfig.privacyURL.absoluteString)) and [Terms of Service](\(ArtOfficialConfig.termsURL.absoluteString)).")) ?? AttributedString("")
        for run in text.runs where run.link != nil {
            text[run.range].underlineStyle = .single
        }
        return text
    }()

    private func message(_ text: String, icon: String, tint: Color) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icon).foregroundStyle(tint)
        }
        .font(.appCallout)
        .foregroundStyle(Color.appPrimaryText)
        .padding(AppSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: AppRadius.md))
    }

    // MARK: Actions

    private var canSubmit: Bool {
        let hasEmail = email.contains("@")
        return mode == .logIn ? hasEmail && !password.isEmpty : hasEmail
    }

    private func submit() {
        guard canSubmit, !account.isWorking else { return }
        Task {
            switch mode {
            case .logIn:
                await account.signIn(email: email, password: password)
                if account.isSignedIn { password = "" }
            case .resetPassword:
                await account.requestPasswordReset(email: email)
            }
        }
    }
}

/// The website's call-to-action: accent fill at all times, slightly dimmed while
/// disabled, brighter on hover, darker while pressed.
private struct ArtOfficialAccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Surface(configuration: configuration)
    }

    private struct Surface: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .brightness(configuration.isPressed ? -0.08 : (isHovering && isEnabled ? 0.06 : 0))
                .opacity(isEnabled ? 1 : 0.7)
                .onHover { isHovering = $0 }
                .animation(.easeOut(duration: 0.12), value: isHovering)
        }
    }
}

/// A tall rounded input like the website's, with an accent ring while focused.
private struct ArtOfficialFieldChrome<Content: View>: View {
    @ViewBuilder var content: Content
    @FocusState private var isFocused: Bool

    var body: some View {
        content
            .textFieldStyle(.plain)
            .font(.appIcon(15))
            .foregroundStyle(Color.appPrimaryText)
            .focused($isFocused)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(Color.appSurface, in: RoundedRectangle(cornerRadius: AppRadius.lg))
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.lg)
                    .strokeBorder(isFocused ? Color.appAccent : Color.appControlBorder, lineWidth: isFocused ? 1.5 : 1)
            )
    }
}

// MARK: - Brand marks

/// The Art Official mark: the arch and circle from the web app's logo, flat (no glow).
struct ArtOfficialMark: View {
    var body: some View {
        SVGPathShape(
            d: "M799.67,399.67c-110.46,0-200,89.54-200,200s89.54,200,200,200,200-89.54,200-200-89.54-200-200-200ZM379.67,399.67c-99.41,0-180,80.59-180,180v220h360v-220c0-99.41-80.59-180-180-180Z",
            viewBox: CGRect(x: 199.67, y: 399.67, width: 800, height: 400)
        )
        .fill(Color.appAccent)
        .aspectRatio(2, contentMode: .fit)
        .accessibilityLabel("Art Official")
    }
}

/// Google's four-colour "G", from the web app's sign-in button.
struct GoogleGLogo: View {
    private static let viewBox = CGRect(x: 0, y: 0, width: 24, height: 24)
    private static let parts: [(String, Color)] = [
        ("M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z", Color(red: 0x42 / 255, green: 0x85 / 255, blue: 0xF4 / 255)),
        ("M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z", Color(red: 0x34 / 255, green: 0xA8 / 255, blue: 0x53 / 255)),
        ("M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z", Color(red: 0xFB / 255, green: 0xBC / 255, blue: 0x05 / 255)),
        ("M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z", Color(red: 0xEA / 255, green: 0x43 / 255, blue: 0x35 / 255)),
    ]

    var body: some View {
        ZStack {
            ForEach(Self.parts.indices, id: \.self) { index in
                SVGPathShape(d: Self.parts[index].0, viewBox: Self.viewBox)
                    .fill(Self.parts[index].1)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// A shape from SVG path data, scaled to fit its frame. Supports the commands
/// the brand marks use: M L H V C S Z, absolute and relative.
struct SVGPathShape: Shape {
    let d: String
    let viewBox: CGRect

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / viewBox.width, rect.height / viewBox.height)
        let offsetX = rect.midX - viewBox.midX * scale
        let offsetY = rect.midY - viewBox.midY * scale
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: offsetX, ty: offsetY)
        return SVGPathParser.path(d).applying(transform)
    }
}

enum SVGPathParser {
    static func path(_ d: String) -> Path {
        var path = Path()
        let tokens = tokenize(d)
        var index = 0
        var command: Character = "M"
        var current = CGPoint.zero
        var start = CGPoint.zero
        var lastControl: CGPoint?

        func number() -> CGFloat {
            guard index < tokens.count, case let .number(value) = tokens[index] else { return 0 }
            index += 1
            return value
        }
        func point(relative: Bool) -> CGPoint {
            let x = number(), y = number()
            return relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
        }

        while index < tokens.count {
            if case let .command(c) = tokens[index] {
                command = c
                index += 1
            }
            let relative = command.isLowercase
            switch command.uppercased().first! {
            case "M":
                current = point(relative: relative)
                start = current
                path.move(to: current)
                command = relative ? "l" : "L"  // Further pairs are line-tos.
                lastControl = nil
            case "L":
                current = point(relative: relative)
                path.addLine(to: current)
                lastControl = nil
            case "H":
                let x = number()
                current.x = relative ? current.x + x : x
                path.addLine(to: current)
                lastControl = nil
            case "V":
                let y = number()
                current.y = relative ? current.y + y : y
                path.addLine(to: current)
                lastControl = nil
            case "C":
                let c1 = point(relative: relative), c2 = point(relative: relative), end = point(relative: relative)
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControl = c2
                current = end
            case "S":
                let c1 = lastControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                let c2 = point(relative: relative), end = point(relative: relative)
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControl = c2
                current = end
            case "Z":
                path.closeSubpath()
                current = start
                lastControl = nil
                // Skip to the next command.
                while index < tokens.count, case .number = tokens[index] { index += 1 }
            default:
                index += 1
            }
        }
        return path
    }

    private enum Token { case command(Character), number(CGFloat) }

    private static func tokenize(_ d: String) -> [Token] {
        let pattern = #"[MmLlHhVvCcSsZz]|[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(d.startIndex..., in: d)
        return regex.matches(in: d, range: range).compactMap { match in
            guard let r = Range(match.range, in: d) else { return nil }
            let text = d[r]
            if let first = text.first, first.isLetter, text.count == 1 { return .command(first) }
            return Double(text).map { .number(CGFloat($0)) }
        }
    }
}
