import AppKit
import SwiftUI

enum AppAppearanceMode: String, CaseIterable, Identifiable {
    /// Follow the macOS system appearance.
    case system
    case dark
    case light

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }

    /// The scheme to hand `.preferredColorScheme(_:)`. Always explicit: for
    /// `.system` it is the Mac's current setting. SwiftUI's
    /// `.preferredColorScheme(nil)` releases the window's AppKit appearance but
    /// leaves SwiftUI's own `colorScheme` on the last forced scheme, so Dark →
    /// System turned only the AppKit-drawn parts light.
    @MainActor
    var preferredColorScheme: ColorScheme {
        switch self {
        case .system: return SystemAppearance.shared.colorScheme
        case .dark: return .dark
        case .light: return .light
        }
    }

    /// AppKit appearance for this mode (`nil` = inherit from the system).
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .dark: return NSAppearance(named: .darkAqua)
        case .light: return NSAppearance(named: .aqua)
        }
    }

    /// Applies the mode at the AppKit level too (menus, panels, alerts). For
    /// System it clears the explicit appearances, then re-reads the Mac's
    /// setting so `preferredColorScheme` resolves against it.
    @MainActor
    func applyToApp() {
        NSApp?.appearance = nsAppearance
        for window in NSApp?.windows ?? [] {
            window.appearance = nsAppearance
        }
        SystemAppearance.shared.refresh()
    }
}

/// The Mac's light/dark setting, which `.system` resolves to.
@MainActor
@Observable
final class SystemAppearance {
    static let shared = SystemAppearance()

    private(set) var colorScheme: ColorScheme = .dark
    @ObservationIgnored private var observation: NSKeyValueObservation?

    private init() { refresh() }

    /// NSApp's effective appearance is the system's only while the app sets
    /// none, so it is read only then. `applyToApp()` calls this after clearing
    /// it for `.system`; KVO calls it when the Mac's setting changes.
    func refresh() {
        guard let app = NSApp else { return }
        if observation == nil {
            observation = app.observe(\.effectiveAppearance) { _, _ in
                Task { @MainActor in SystemAppearance.shared.refresh() }
            }
        }
        guard app.appearance == nil else { return }
        let scheme: ColorScheme = app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        if scheme != colorScheme { colorScheme = scheme }
    }
}

private enum ThemePalette {
    static func color(
        dark: (red: Int, green: Int, blue: Int),
        light: (red: Int, green: Int, blue: Int)? = nil
    ) -> Color {
        color(
            dark: (dark.red, dark.green, dark.blue, 1),
            light: light.map { ($0.red, $0.green, $0.blue, 1) }
        )
    }

    static func color(
        dark: (red: Int, green: Int, blue: Int, alpha: CGFloat),
        light: (red: Int, green: Int, blue: Int, alpha: CGFloat)? = nil
    ) -> Color {
        let darkColor = nsColor(red: dark.red, green: dark.green, blue: dark.blue, alpha: dark.alpha)
        let lightColor = light.map {
            nsColor(red: $0.red, green: $0.green, blue: $0.blue, alpha: $0.alpha)
        } ?? nsColor(
            red: 255 - dark.red,
            green: 255 - dark.green,
            blue: 255 - dark.blue,
            alpha: dark.alpha
        )

        return Color(nsColor: NSColor(name: nil) { appearance in
            let bestMatch = appearance.bestMatch(from: [.darkAqua, .aqua])
            return bestMatch == .darkAqua ? darkColor : lightColor
        })
    }

    private static func nsColor(red: Int, green: Int, blue: Int, alpha: CGFloat) -> NSColor {
        NSColor(
            calibratedRed: CGFloat(red) / 255.0,
            green: CGFloat(green) / 255.0,
            blue: CGFloat(blue) / 255.0,
            alpha: alpha
        )
    }
}

// MARK: - Brand Colors (website v2)
//
// Explorer v2 uses the Art Official v2 design system (app.artofficial.world,
// prompt-library/v2/app/index.css): flat nested greys, white for whatever is
// chosen, fuchsia (`appAction`) for the one main action on a screen. Depth is
// four flat steps: ground → panel → card → raise. The v1 token names are kept
// so every view picks the new look up; the comments name the v2 token.

extension Color {
    /// v2 `ground`: the window, behind the panels.
    static let appGround = ThemePalette.color(dark: (12, 12, 13), light: (241, 241, 243))

    /// v2 `panel`: sidebar, browser and details panels, menus, windows.
    static let appBackground = ThemePalette.color(dark: (25, 25, 27), light: (255, 255, 255))

    /// v2 `card`: tiles and cards inside a panel.
    static let appSurface = ThemePalette.color(dark: (31, 31, 34), light: (244, 244, 246))

    /// v2 `raise`: quiet buttons, round icon buttons, the chosen menu row.
    static let appElevatedSurface = ThemePalette.color(dark: (38, 38, 40), light: (232, 232, 236))

    /// v2 `raise-2`: hover on `raise`; switch track when off.
    static let appRaise2 = ThemePalette.color(dark: (48, 48, 51), light: (220, 220, 225))

    /// v2 `pill`: fields, search bars and segmented-control frames (with `appLine`).
    static let appPill = ThemePalette.color(dark: (26, 26, 28), light: (255, 255, 255))

    /// v2 `line`: border of fields and pill groups.
    static let appLine = ThemePalette.color(dark: (42, 42, 45), light: (222, 222, 227))

    /// v2 `dash`: dashed drop zones, the idle status dot, the Spark swatch.
    static let appDash = ThemePalette.color(dark: (58, 58, 62), light: (196, 196, 204))

    /// v2 `accent`: fuchsia for text and glyph tints (passes 4.5:1 as text).
    static let appAccent = ThemePalette.color(dark: (232, 121, 249), light: (162, 28, 175))

    /// Accent hover.
    static let appAccentHover = ThemePalette.color(dark: (240, 171, 252), light: (134, 25, 143))

    /// v2 `action`: the one main button per screen, white text on it. Same in both themes.
    static let appAction = Color(red: 0xC0 / 255.0, green: 0x26 / 255.0, blue: 0xD3 / 255.0)
    /// v2 `action-hover`.
    static let appActionHover = Color(red: 0xA2 / 255.0, green: 0x1C / 255.0, blue: 0xAF / 255.0)
    /// v2 `dot`: focus ring, notification and favourite dots. Same in both themes.
    static let appDot = Color(red: 0xD9 / 255.0, green: 0x46 / 255.0, blue: 0xEF / 255.0)

    /// v2 `chosen` / `chosen-ink`: the selected segment, tab or sidebar row.
    static let appChosen = ThemePalette.color(dark: (255, 255, 255), light: (20, 20, 22))
    static let appChosenInk = ThemePalette.color(dark: (17, 17, 17), light: (255, 255, 255))

    /// v2 `credit`: credit counts and caution.
    static let appCredit = ThemePalette.color(dark: (250, 204, 21), light: (161, 98, 7))
    /// v2 `live`: something running.
    static let appLive = ThemePalette.color(dark: (90, 169, 255), light: (29, 111, 214))

    /// Provider marks beside a model name (and nowhere else).
    static let providerGoogle = ThemePalette.color(dark: (138, 180, 248), light: (26, 115, 232))
    static let providerByteDance = ThemePalette.color(dark: (52, 211, 153), light: (4, 120, 87))

    /// Plan colours: always next to the plan's name, never instead of it.
    static let planSpark = ThemePalette.color(dark: (161, 161, 170), light: (113, 113, 122))
    static let planCreator = ThemePalette.color(dark: (232, 121, 249), light: (162, 28, 175))
    static let planVisionary = ThemePalette.color(dark: (34, 211, 238), light: (14, 116, 144))
    static let planOmnipotent = ThemePalette.color(dark: (251, 191, 36), light: (180, 83, 9))

    /// Explorer glyph cells (suite branding package): one colour per app it opens.
    static let brandMood = ThemePalette.color(dark: (0xE8, 0x79, 0xF9), light: (0xC0, 0x26, 0xD3))
    static let brandStory = ThemePalette.color(dark: (0xFF, 0x8A, 0x7A), light: (0xE0, 0x44, 0x5E))
    static let brandImages = ThemePalette.color(dark: (0x7C, 0xB4, 0xFF), light: (0x3B, 0x63, 0xD9))
    static let brandStack = ThemePalette.color(dark: (0xFB, 0xBF, 0x24), light: (0xD9, 0x77, 0x06))

    /// Scrollbar thumb: v2 `edge`.
    static let appThumb = ThemePalette.color(dark: (46, 46, 49), light: (196, 196, 204))

    /// v2 `ink-3`: eyebrows, hints, placeholders, counts.
    static let appMuted = ThemePalette.color(dark: (163, 163, 168), light: (104, 104, 113))

    /// v2 `ink-2`: descriptions and inactive labels.
    static let appSecondaryText = ThemePalette.color(dark: (201, 201, 205), light: (63, 63, 70))

    /// v2 `ink`: main text and icons.
    static let appPrimaryText = ThemePalette.color(dark: (242, 242, 244), light: (20, 20, 22))

    /// Hover highlight for rows/items.
    static let appHover = ThemePalette.color(
        dark: (0xFF, 0xFF, 0xFF, 0.05),
        light: (0x00, 0x00, 0x00, 0.04)
    )

    /// Selected item highlight: v2 `raise-2` (chosen menu rows are neutral, never fuchsia).
    static let appSelected = Color.appRaise2

    /// v2 `edge`: border of panels, menus and windows; dividers.
    static let appBorder = ThemePalette.color(dark: (46, 46, 49), light: (226, 226, 231))

    /// Stronger border for controls: v2 `dash`.
    static let appControlBorder = Color.appDash

    /// Success green.
    static let appSuccess = ThemePalette.color(dark: (0x4A, 0xDE, 0x80), light: (0x15, 0x80, 0x3D))

    /// v2 `danger`: errors and deletes. Text on a danger fill is `appBackground`.
    static let appError = ThemePalette.color(dark: (252, 165, 165), light: (185, 28, 28))

    /// Sidebar background: v2 `panel`.
    static let appSidebarBackground = Color.appBackground

    /// Sidebar section headers: v2 `ink-3` (eyebrows).
    static let appSidebarHeaderText = Color.appMuted
    /// Sidebar row labels when not selected: v2 `ink-2`.
    static let appSidebarText = Color.appSecondaryText
    /// Sidebar counts, paths, hints and chevrons: v2 `ink-3`.
    static let appSidebarSecondaryText = Color.appMuted

    /// Canvas background behind fullscreen/lightbox imagery.
    static let appCanvasBackground = ThemePalette.color(dark: (0x00, 0x00, 0x00), light: (241, 241, 243))

    /// Overlay chrome for floating controls on images: v2 `scrim` at 70% (dark in both themes).
    static let appOverlaySurface = ThemePalette.color(
        dark: (12, 12, 13, 0.70),
        light: (12, 12, 13, 0.70)
    )
    static let appOverlayStroke = ThemePalette.color(
        dark: (0xFF, 0xFF, 0xFF, 0.12),
        light: (0xFF, 0xFF, 0xFF, 0.12)
    )
    static let appOverlayDivider = ThemePalette.color(
        dark: (0xFF, 0xFF, 0xFF, 0.14),
        light: (0xFF, 0xFF, 0xFF, 0.14)
    )
    static let appOverlayActiveFill = ThemePalette.color(
        dark: (0xFF, 0xFF, 0xFF, 0.14),
        light: (0xFF, 0xFF, 0xFF, 0.14)
    )
    static let appShadowColor = ThemePalette.color(
        dark: (0x00, 0x00, 0x00, 0.35),
        light: (0x00, 0x00, 0x00, 0.12)
    )
}

// MARK: - File Type Badge Colors

extension Color {
    /// .plib badge: vivid magenta
    static let badgePlib = Color(red: 0xD9 / 255.0, green: 0x00 / 255.0, blue: 0xD9 / 255.0)
    /// .aoe badge: electric purple
    static let badgeAoe = Color(red: 0x8B / 255.0, green: 0x5C / 255.0, blue: 0xF6 / 255.0)
    /// .mlmboard (Mood board) badge: deep gold
    static let badgeMood = Color(red: 0xCA / 255.0, green: 0x8A / 255.0, blue: 0x04 / 255.0)
    /// .stry / .mlseq (Story project) badge: indigo
    static let badgeStory = Color(red: 0x63 / 255.0, green: 0x66 / 255.0, blue: 0xF1 / 255.0)
    /// PNG badge: teal
    static let badgePng = Color(red: 0x06 / 255.0, green: 0xB6 / 255.0, blue: 0xD4 / 255.0)
    /// JPEG badge: amber
    static let badgeJpg = Color(red: 0xF9 / 255.0, green: 0x73 / 255.0, blue: 0x16 / 255.0)
    /// WebP badge: green
    static let badgeWebp = Color(red: 0x22 / 255.0, green: 0xC5 / 255.0, blue: 0x5E / 255.0)
    /// GIF badge: pink
    static let badgeGif = Color(red: 0xEC / 255.0, green: 0x48 / 255.0, blue: 0x99 / 255.0)
    /// Video badge: red
    static let badgeVideo = Color(red: 0xEF / 255.0, green: 0x44 / 255.0, blue: 0x44 / 255.0)
    /// Audio badge: violet
    static let badgeAudio = Color(red: 0xA7 / 255.0, green: 0x55 / 255.0, blue: 0xF5 / 255.0)
    /// Other image badge: blue
    static let badgeImage = Color(red: 0x3B / 255.0, green: 0x82 / 255.0, blue: 0xF6 / 255.0)
    /// Generic file badge: gray
    static let badgeFile = Color(red: 0x6B / 255.0, green: 0x72 / 255.0, blue: 0x80 / 255.0)
    /// Favorite pin: gold
    static let favoriteGold = Color(red: 0xFA / 255.0, green: 0xCC / 255.0, blue: 0x15 / 255.0)
}

// MARK: - Analysis Segment Colors

extension Color {
    static let segmentFullPrompt = Color(red: 0.56, green: 0.64, blue: 0.80)
    static let segmentBrief = Color(red: 0.60, green: 0.80, blue: 0.60)
    static let segmentSubject = Color(red: 0.85, green: 0.65, blue: 0.45)
    static let segmentAction = Color(red: 0.85, green: 0.50, blue: 0.50)
    static let segmentPlace = Color(red: 0.55, green: 0.75, blue: 0.75)
    static let segmentStyle = Color(red: 0.75, green: 0.55, blue: 0.80)
    static let segmentLighting = Color(red: 0.90, green: 0.85, blue: 0.45)
    static let segmentCamera = Color(red: 0.50, green: 0.65, blue: 0.85)
    static let segmentPalette = Color(red: 0.80, green: 0.55, blue: 0.65)
    static let segmentMood = Color(red: 0.65, green: 0.80, blue: 0.55)
}

// MARK: - Text-safe Colour Variants
//
// The decorative badge / segment / favourite colours above are tuned for fills
// and dots. Used as text or thin glyphs they wash out on light surfaces, so
// these variants keep the hue but meet ~4.5:1 on appCanvasBackground,
// appSurface, appBackground and appSidebarBackground in both modes.

extension Color {
    static let favoriteGoldText = ThemePalette.color(dark: (0xFA, 0xCC, 0x15), light: (0x7A, 0x5A, 0x00))

    static let segmentFullPromptText = ThemePalette.color(dark: (0x8F, 0xA3, 0xCC), light: (0x3D, 0x5A, 0x8C))
    static let segmentBriefText = ThemePalette.color(dark: (0x99, 0xCC, 0x99), light: (0x2F, 0x6B, 0x2F))
    static let segmentSubjectText = ThemePalette.color(dark: (0xD9, 0xA6, 0x73), light: (0x85, 0x50, 0x1F))
    static let segmentActionText = ThemePalette.color(dark: (0xD9, 0x80, 0x80), light: (0xA3, 0x3A, 0x3A))
    static let segmentPlaceText = ThemePalette.color(dark: (0x8C, 0xBF, 0xBF), light: (0x2B, 0x63, 0x63))
    static let segmentStyleText = ThemePalette.color(dark: (0xBF, 0x8C, 0xCC), light: (0x7A, 0x3D, 0x8A))
    static let segmentLightingText = ThemePalette.color(dark: (0xE6, 0xD9, 0x73), light: (0x6E, 0x5F, 0x00))
    static let segmentCameraText = ThemePalette.color(dark: (0x80, 0xA6, 0xD9), light: (0x2F, 0x5A, 0x99))
    static let segmentPaletteText = ThemePalette.color(dark: (0xCC, 0x8C, 0xA6), light: (0x8C, 0x3D, 0x5A))
    static let segmentMoodText = ThemePalette.color(dark: (0xA6, 0xCC, 0x8C), light: (0x42, 0x6B, 0x2C))

    static let badgePlibText = ThemePalette.color(dark: (0xE8, 0x60, 0xE8), light: (0xA0, 0x00, 0xA0))
    static let badgeAoeText = ThemePalette.color(dark: (0xA3, 0x88, 0xF9), light: (0x6A, 0x3C, 0xD6))
    static let badgeMoodText = ThemePalette.color(dark: (0xEA, 0xB3, 0x08), light: (0x7A, 0x5C, 0x00))
    static let badgeStoryText = ThemePalette.color(dark: (0x8B, 0x8F, 0xF8), light: (0x3F, 0x42, 0xC9))
    static let badgePngText = ThemePalette.color(dark: (0x06, 0xB6, 0xD4), light: (0x0B, 0x6A, 0x7B))
    static let badgeJpgText = ThemePalette.color(dark: (0xF9, 0x73, 0x16), light: (0xA8, 0x46, 0x00))
    static let badgeWebpText = ThemePalette.color(dark: (0x22, 0xC5, 0x5E), light: (0x18, 0x73, 0x3A))
    static let badgeGifText = ThemePalette.color(dark: (0xF0, 0x6A, 0xAA), light: (0xB0, 0x21, 0x5F))
    static let badgeVideoText = ThemePalette.color(dark: (0xF0, 0x60, 0x60), light: (0xBD, 0x25, 0x25))
    static let badgeAudioText = ThemePalette.color(dark: (0xB7, 0x7A, 0xF7), light: (0x7B, 0x32, 0xC2))
    static let badgeImageText = ThemePalette.color(dark: (0x5B, 0x9A, 0xF8), light: (0x23, 0x56, 0xC2))
    static let badgeFileText = ThemePalette.color(dark: (0x9C, 0xA3, 0xAF), light: (0x52, 0x58, 0x62))

    /// Text drawn on a solid `appAccent` fill (small badges). Near-black on the
    /// bright dark-mode fuchsia, white on the deeper light-mode magenta.
    static let appOnAccent = ThemePalette.color(dark: (0x1A, 0x06, 0x20), light: (0xFF, 0xFF, 0xFF))
    /// Text on `appAction` (white, 4.7:1).
    static let appOnAction = Color.white

    /// Label colour for a filled button in its disabled state (on appElevatedSurface).
    static let appDisabledText = ThemePalette.color(dark: (0xA1, 0xA1, 0xAA), light: (0x5E, 0x5E, 0x55))
}

// MARK: - Analysis Segment Lookup

extension Color {
    /// Decorative segment colour for a prompt-analysis key (fills, strokes).
    static func segment(forAnalysisKey key: String) -> Color? {
        switch key {
        case "fullPrompt": return .segmentFullPrompt
        case "shortDescription": return .segmentBrief
        case "subject": return .segmentSubject
        case "subjectPose": return .segmentAction
        case "composition": return .segmentPlace
        case "artStyle": return .segmentStyle
        case "cameraSettings": return .segmentCamera
        case "lighting": return .segmentLighting
        case "colorPalette": return .segmentPalette
        case "mood": return .segmentMood
        default: return nil
        }
    }

    /// Text-safe segment colour for a prompt-analysis key (labels, glyphs).
    static func segmentText(forAnalysisKey key: String) -> Color? {
        switch key {
        case "fullPrompt": return .segmentFullPromptText
        case "shortDescription": return .segmentBriefText
        case "subject": return .segmentSubjectText
        case "subjectPose": return .segmentActionText
        case "composition": return .segmentPlaceText
        case "artStyle": return .segmentStyleText
        case "cameraSettings": return .segmentCameraText
        case "lighting": return .segmentLightingText
        case "colorPalette": return .segmentPaletteText
        case "mood": return .segmentMoodText
        default: return nil
        }
    }
}

// MARK: - Finder Label Colours
//
// Fills for Finder colour-label dots, stripes and swatches (Finder's hues), plus
// text-safe variants (~4.5:1 on the app surfaces in both modes) for label names
// and thin glyphs.

extension Color {
    static let labelRed = ThemePalette.color(dark: (0xFF, 0x45, 0x3A), light: (0xFF, 0x3B, 0x30))
    static let labelOrange = ThemePalette.color(dark: (0xFF, 0x9F, 0x0A), light: (0xFF, 0x95, 0x00))
    static let labelYellow = ThemePalette.color(dark: (0xFF, 0xD6, 0x0A), light: (0xF5, 0xC4, 0x00))
    static let labelGreen = ThemePalette.color(dark: (0x32, 0xD7, 0x4B), light: (0x28, 0xCD, 0x41))
    static let labelBlue = ThemePalette.color(dark: (0x0A, 0x84, 0xFF), light: (0x00, 0x7A, 0xFF))
    static let labelPurple = ThemePalette.color(dark: (0xBF, 0x5A, 0xF2), light: (0xAF, 0x52, 0xDE))
    static let labelGray = ThemePalette.color(dark: (0x98, 0x98, 0x9D), light: (0x8E, 0x8E, 0x93))

    static let labelRedText = ThemePalette.color(dark: (0xFF, 0x6B, 0x62), light: (0xB3, 0x26, 0x1E))
    static let labelOrangeText = ThemePalette.color(dark: (0xFF, 0xA8, 0x33), light: (0xA3, 0x52, 0x00))
    static let labelYellowText = ThemePalette.color(dark: (0xFF, 0xD6, 0x0A), light: (0x7A, 0x5C, 0x00))
    static let labelGreenText = ThemePalette.color(dark: (0x4A, 0xDB, 0x62), light: (0x1E, 0x7A, 0x30))
    static let labelBlueText = ThemePalette.color(dark: (0x40, 0x9C, 0xFF), light: (0x00, 0x58, 0xC7))
    static let labelPurpleText = ThemePalette.color(dark: (0xC9, 0x7B, 0xF5), light: (0x8A, 0x2B, 0xB8))
    static let labelGrayText = ThemePalette.color(dark: (0xA1, 0xA1, 0xAA), light: (0x5E, 0x5E, 0x63))
}

extension FinderLabel {
    /// Decorative fill (dots, stripes, swatches). `.none` is muted.
    var color: Color {
        switch self {
        case .none: return .appMuted
        case .red: return .labelRed
        case .orange: return .labelOrange
        case .yellow: return .labelYellow
        case .green: return .labelGreen
        case .blue: return .labelBlue
        case .purple: return .labelPurple
        case .gray: return .labelGray
        }
    }

    /// Text-safe variant for label names and thin glyphs.
    var textColor: Color {
        switch self {
        case .none: return .appMuted
        case .red: return .labelRedText
        case .orange: return .labelOrangeText
        case .yellow: return .labelYellowText
        case .green: return .labelGreenText
        case .blue: return .labelBlueText
        case .purple: return .labelPurpleText
        case .gray: return .labelGrayText
        }
    }
}

extension FileFlag {
    /// Text-safe tint for the flag glyph (pick = accent, reject = error red).
    var tint: Color {
        switch self {
        case .pick: return .appAccent
        case .unflagged: return .appMuted
        case .reject: return .appError
        }
    }
}

// MARK: - Font Helpers
//
// v2 type: Montserrat (500 body, 600 controls, 700 emphasis) and Oswald 700
// uppercase for display titles. Both ship in Contents/Resources/Fonts (OFL),
// registered by ATSApplicationFontsPath and, for `swift run`, AppFonts.register().

enum AppFontName {
    static let medium = "Montserrat-Medium"
    static let semibold = "Montserrat-SemiBold"
    static let bold = "Montserrat-Bold"
    static let display = "Oswald-Bold"
    static let displayMedium = "Oswald-Medium"

    static func sans(_ weight: Font.Weight) -> String {
        switch weight {
        case .bold, .heavy, .black: return bold
        case .semibold: return semibold
        default: return medium
        }
    }
}

extension Font {
    /// Montserrat at a v2 weight (regular maps to 500, the v2 body weight).
    static func appSans(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        Font.custom(AppFontName.sans(weight), fixedSize: size)
    }

    /// Oswald 700 for uppercase display titles (pair with `.textCase(.uppercase)`).
    static func appDisplay(_ size: CGFloat) -> Font {
        Font.custom(AppFontName.display, fixedSize: size)
    }

    static let appLargeTitle = Font.appSans(20, .bold)
    static let appTitle = Font.appSans(14, .semibold)
    static let appHeadline = Font.appSans(13, .semibold)
    static let appBody = Font.appSans(13)
    static let appCallout = Font.appSans(12)
    static let appCalloutEmphasis = Font.appSans(12, .semibold)
    static let appCaption = Font.appSans(11)
    static let appCaptionEmphasis = Font.appSans(11, .semibold)
    static let appFootnote = Font.appSans(10)
    static let appMicro = Font.appSans(9, .bold)
    static let appMono = Font.system(size: 12, design: .monospaced)

    /// v2 eyebrow: 10px bold, wide tracking, uppercase (add `.tracking(2)` and `.textCase(.uppercase)`).
    static let appEyebrow = Font.appSans(10, .bold)

    // Sidebar
    static let appSidebarHeader = Font.appSans(10, .bold)
    static let appSidebarItem = Font.appSans(13, .semibold)
    static let appSidebarItemEmphasis = Font.appSans(13, .bold)
    static let appSidebarDetail = Font.appSans(11)

    /// Point-size sizing for SF Symbols and other glyphs.
    static func appIcon(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        Font.system(size: size, weight: weight)
    }
}

/// Registers the bundled fonts when the app runs outside its .app bundle
/// (`swift run`, tests). The packaged app gets them from ATSApplicationFontsPath.
enum AppFonts {
    private static var registered = false

    static func register() {
        guard !registered else { return }
        registered = true
        if NSFont(name: AppFontName.medium, size: 12) != nil { return }
        var candidates: [URL] = []
        if let res = Bundle.main.resourceURL { candidates.append(res.appendingPathComponent("Fonts")) }
        // Source checkout: <package>/Resources/Fonts, two levels up from App/.
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Fonts")
        candidates.append(source)
        for dir in candidates {
            guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            let fonts = files.filter { ["ttf", "otf"].contains($0.pathExtension.lowercased()) }
            guard !fonts.isEmpty else { continue }
            for url in fonts { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
            return
        }
    }
}

// MARK: - Radius & Spacing

enum AppRadius {
    /// v2 `radius-panel`: panels, banners, menus, windows.
    static let panel: CGFloat = 22
    /// v2 `radius-tile`: tiles, art, menu rows, text areas.
    static let tile: CGFloat = 14
    /// v2 `radius-control`: tooltips, thumbnails.
    static let control: CGFloat = 10
    static let xs: CGFloat = 4
    static let sm: CGFloat = 6
    static let md: CGFloat = 8
    static let lg: CGFloat = 12
    static let xl: CGFloat = 16
    static let xxl: CGFloat = 20
}

enum AppSpacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 6
    static let md: CGFloat = 8
    static let lg: CGFloat = 12
    static let xl: CGFloat = 16
    static let xxl: CGFloat = 24
    static let xxxl: CGFloat = 32
}

enum LayoutMetrics {
    static let panelHeaderHeight: CGFloat = 44
}
