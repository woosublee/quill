import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Design tokens shared by the Mac and the iPhone (#623, #697). Names and
/// values match docs/design-system/tokens.json (`space-12` is
/// `QuillSpacing.space12`). A token can have a value per platform, as the
/// note toolbar's buttons do. QuillDesignTokensTests compares every token
/// here with that file. New views take their values from here instead of
/// writing literals.

public enum QuillSpacing {
    public static let space2: CGFloat = 2
    public static let space3: CGFloat = 3
    public static let space4: CGFloat = 4
    public static let space5: CGFloat = 5
    public static let space6: CGFloat = 6
    public static let space7: CGFloat = 7
    public static let space8: CGFloat = 8
    public static let space9: CGFloat = 9
    public static let space10: CGFloat = 10
    public static let space12: CGFloat = 12
    public static let space14: CGFloat = 14
    public static let space16: CGFloat = 16
    public static let space20: CGFloat = 20
    public static let space22: CGFloat = 22
    public static let space24: CGFloat = 24
    public static let space32: CGFloat = 32
    public static let space40: CGFloat = 40
    public static let space60: CGFloat = 60

    /// Every step by its token name, smallest first.
    public static let scale: [(name: String, value: CGFloat)] = [
        ("space-2", space2), ("space-3", space3), ("space-4", space4),
        ("space-5", space5), ("space-6", space6), ("space-7", space7), ("space-8", space8), ("space-9", space9),
        ("space-10", space10), ("space-12", space12), ("space-14", space14),
        ("space-16", space16), ("space-20", space20), ("space-22", space22), ("space-24", space24),
        ("space-32", space32), ("space-40", space40), ("space-60", space60),
    ]
}

public enum QuillRadius {
    public static let radius3: CGFloat = 3
    public static let radius6: CGFloat = 6
    public static let radius7: CGFloat = 7
    public static let radius8: CGFloat = 8
    public static let radius9: CGFloat = 9
    public static let radius10: CGFloat = 10
    public static let radius12: CGFloat = 12
    public static let radius16: CGFloat = 16
    public static let radius18: CGFloat = 18
    public static let radius20: CGFloat = 20
    public static let radius26: CGFloat = 26

    /// Every step by its token name, smallest first. Capsules use `Capsule()`.
    public static let scale: [(name: String, value: CGFloat)] = [
        ("radius-3", radius3), ("radius-6", radius6), ("radius-7", radius7), ("radius-8", radius8),
        ("radius-9", radius9), ("radius-10", radius10), ("radius-12", radius12),
        ("radius-16", radius16), ("radius-18", radius18), ("radius-20", radius20),
        ("radius-26", radius26),
    ]
}

/// Colors that are not plain system colors. Everything else uses the system
/// semantic colors (`.primary`, `.secondary`, `Color.accentColor`).
public enum QuillColor {
    public struct RGB: Sendable {
        public let red: Double
        public let green: Double
        public let blue: Double

        public var color: Color { Color(red: red, green: green, blue: blue) }
    }

    /// A fill or stroke drawn as the label color, white, or the accent color
    /// at some opacity. `primary` follows the appearance (dark ink in light,
    /// light ink in dark); `accent` is `Color.accentColor`, the system accent
    /// the user picked.
    public struct Tint: Sendable, Equatable {
        public enum Base: Sendable, Equatable {
            case primary
            case white
            case accent
        }

        public let base: Base
        public let opacity: Double

        /// The same base at another opacity (a fill strengthened under
        /// Increase Contrast).
        public func withOpacity(_ opacity: Double) -> Tint {
            Tint(base: base, opacity: opacity)
        }

        public var color: Color {
            switch base {
            case .primary: return Color.primary.opacity(opacity)
            case .white: return Color.white.opacity(opacity)
            case .accent: return Color.accentColor.opacity(opacity)
            }
        }
    }

    /// An opaque color for each appearance.
    public struct SchemeRGB: Sendable {
        public let light: RGB
        public let dark: RGB

        public func color(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? dark.color : light.color
        }

        /// One color that follows the window's appearance by itself, for a
        /// static tint that has no color scheme at hand (the issue icons and
        /// the warning label). A
        /// view that forces a scheme on part of a window should use
        /// `color(for:)` instead.
        public var dynamicColor: Color {
            #if os(macOS)
            let lightColor = NSColor(srgbRed: light.red, green: light.green, blue: light.blue, alpha: 1)
            let darkColor = NSColor(srgbRed: dark.red, green: dark.green, blue: dark.blue, alpha: 1)
            return Color(nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
            })
            #else
            let lightColor = UIColor(red: light.red, green: light.green, blue: light.blue, alpha: 1)
            let darkColor = UIColor(red: dark.red, green: dark.green, blue: dark.blue, alpha: 1)
            return Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark ? darkColor : lightColor
            })
            #endif
        }
    }

    /// `surface-page-iphone`: the iPhone app's page background, every
    /// screen's but an open note's (#F5F5F7, #1C1C1E; iOS
    /// `backgroundPrimary`).
    public static let surfacePageIPhone = SchemeRGB(
        light: RGB(red: 245.0 / 255, green: 245.0 / 255, blue: 247.0 / 255),
        dark: RGB(red: 28.0 / 255, green: 28.0 / 255, blue: 30.0 / 255)
    )

    /// `surface-sidebar-iphone`: the note list's column when it sits beside
    /// the note in a wide iPad window (quill-universal-private#306), like the Mac's sidebar: a step
    /// apart from the note page (`surface-note`), darker in light
    /// mode (#E9E9EE) and lighter in dark mode (#26262A), as the Mac's
    /// sidebar sits against its note.
    public static let surfaceSidebarIPhone = SchemeRGB(
        light: RGB(red: 233.0 / 255, green: 233.0 / 255, blue: 238.0 / 255),
        dark: RGB(red: 38.0 / 255, green: 38.0 / 255, blue: 42.0 / 255)
    )

    /// `surface-note` on iOS: the Mac's note page colors as fixed values
    /// (#FFFFFF, #1E1E1E), so an open note reads the same on both apps
    /// (#697, 2026-12-12). The rest of the iPhone app keeps
    /// `surface-page-iphone`.
    public static let surfaceNoteIPhone = SchemeRGB(
        light: RGB(red: 1, green: 1, blue: 1),
        dark: RGB(red: 30.0 / 255, green: 30.0 / 255, blue: 30.0 / 255)
    )

    /// `surface-note`: the background of a note's page, which the
    /// work-status wash is drawn in. The Mac draws the system text
    /// background (`textBackgroundColor`, `surface-text` in tokens.json);
    /// iOS draws the same colors, `surfaceNoteIPhone`.
    public static func surfaceNote(for colorScheme: ColorScheme) -> Color {
        #if os(macOS)
        Color(nsColor: .textBackgroundColor)
        #else
        surfaceNoteIPhone.color(for: colorScheme)
        #endif
    }

    /// A tint for each appearance.
    public struct SchemeTint: Sendable, Equatable {
        public let light: Tint
        public let dark: Tint

        public func color(for colorScheme: ColorScheme) -> Color {
            tint(for: colorScheme).color
        }

        public func tint(for colorScheme: ColorScheme) -> Tint {
            colorScheme == .dark ? dark : light
        }
    }

    /// `issue-warning`: amber for warnings, on both apps. Light mode uses a
    /// darker amber (#C47318) that reaches 3:1 on a light background; dark
    /// mode keeps the muted amber (#F2B35C) (#736 Q2). The light value is
    /// already stronger than the system orange, so Increase Contrast keeps
    /// it (the system orange's high-contrast light color is lighter). For icons and
    /// short status text (a caption next to a control); long text stays
    /// secondary.
    public static let issueWarningRGB = SchemeRGB(
        light: RGB(red: 0xC4 / 255.0, green: 0x73 / 255.0, blue: 0x18 / 255.0),
        dark: RGB(red: 0.95, green: 0.70, blue: 0.36)
    )
    /// `issue-error`: red for error icons and error text. Light mode uses a
    /// darker red (#D70015) that reaches 4.5:1 on a light background; dark
    /// mode keeps the softened red (#FF7A70) (#736 Q2, both apps). Like
    /// `issue-warning`, it keeps these values under Increase Contrast.
    public static let issueErrorRGB = SchemeRGB(
        light: RGB(red: 0xD7 / 255.0, green: 0x00 / 255.0, blue: 0x15 / 255.0),
        dark: RGB(red: 1.0, green: 0.48, blue: 0.44)
    )

    public static let issueWarning = issueWarningRGB.dynamicColor
    /// `issue-warning` on a surface that is always dark (the recording
    /// overlay), whatever the system appearance.
    public static let issueWarningOnDark = issueWarningRGB.dark.color

    /// `status-recording`: recording, and a failed note's dot. The system
    /// red, so it follows Increase Contrast on both apps (#736 Q2).
    public static let statusRecording = Color.red
    /// `status-processing`: work in progress, the record button while
    /// recording, a recovered note. Light mode uses a darker orange
    /// (#B95000) that reaches 3:1 on a light background; dark mode keeps the
    /// system orange (#FF9F0A, with its Increase Contrast step) (#736 Q2,
    /// both apps).
    public static let statusProcessingRGB = SchemeRGB(
        light: RGB(red: 0xB9 / 255.0, green: 0x50 / 255.0, blue: 0x00 / 255.0),
        dark: RGB(red: 0xFF / 255.0, green: 0x9F / 255.0, blue: 0x0A / 255.0)
    )
    public static let statusProcessing = darkerInLight(statusProcessingRGB.light, dark: .orange)
    /// `status-done`: a finished note's dot. Light mode uses a darker green
    /// (#1F7A36) that reaches 3:1 on a light background; dark mode keeps the
    /// system green (#32D74B, with its Increase Contrast step) (#736 Q2,
    /// both apps).
    public static let statusDoneRGB = SchemeRGB(
        light: RGB(red: 0x1F / 255.0, green: 0x7A / 255.0, blue: 0x36 / 255.0),
        dark: RGB(red: 0x32 / 255.0, green: 0xD7 / 255.0, blue: 0x4B / 255.0)
    )
    public static let statusDone = darkerInLight(statusDoneRGB.light, dark: .green)

    /// `speaker-1` to `speaker-12`: who says what in a transcript (#190), each
    /// 4.5:1 on the note page.
    public static let speakerRGBs: [SchemeRGB] = [
        SchemeRGB(
            light: RGB(red: 0x00 / 255.0, green: 0x62 / 255.0, blue: 0xCC / 255.0),
            dark: RGB(red: 0x5F / 255.0, green: 0xB0 / 255.0, blue: 0xFF / 255.0)),
        SchemeRGB(
            light: RGB(red: 0xB0 / 255.0, green: 0x4A / 255.0, blue: 0x00 / 255.0),
            dark: RGB(red: 0xFF / 255.0, green: 0xAB / 255.0, blue: 0x5E / 255.0)),
        SchemeRGB(
            light: RGB(red: 0x7A / 255.0, green: 0x3F / 255.0, blue: 0xB5 / 255.0),
            dark: RGB(red: 0xC7 / 255.0, green: 0x9B / 255.0, blue: 0xF2 / 255.0)),
        SchemeRGB(
            light: RGB(red: 0x1F / 255.0, green: 0x7A / 255.0, blue: 0x36 / 255.0),
            dark: RGB(red: 0x5F / 255.0, green: 0xD4 / 255.0, blue: 0x7C / 255.0)),
        SchemeRGB(
            light: RGB(red: 0xB0 / 255.0, green: 0x30 / 255.0, blue: 0x6A / 255.0),
            dark: RGB(red: 0xFF / 255.0, green: 0x8F / 255.0, blue: 0xBF / 255.0)),
        SchemeRGB(
            light: RGB(red: 0x00 / 255.0, green: 0x73 / 255.0, blue: 0x7A / 255.0),
            dark: RGB(red: 0x5C / 255.0, green: 0xD0 / 255.0, blue: 0xD8 / 255.0)),
        SchemeRGB(
            light: RGB(red: 0x8A / 255.0, green: 0x5A / 255.0, blue: 0x00 / 255.0),
            dark: RGB(red: 0xE8 / 255.0, green: 0xC2 / 255.0, blue: 0x5A / 255.0)),
        SchemeRGB(
            light: RGB(red: 0x4B / 255.0, green: 0x55 / 255.0, blue: 0xB8 / 255.0),
            dark: RGB(red: 0xA3 / 255.0, green: 0xAB / 255.0, blue: 0xFF / 255.0)),
        SchemeRGB(
            light: RGB(red: 0xC4 / 255.0, green: 0x28 / 255.0, blue: 0x1C / 255.0),
            dark: RGB(red: 0xFF / 255.0, green: 0x90 / 255.0, blue: 0x88 / 255.0)),
        SchemeRGB(
            light: RGB(red: 0x5A / 255.0, green: 0x6A / 255.0, blue: 0x00 / 255.0),
            dark: RGB(red: 0xC3 / 255.0, green: 0xD8 / 255.0, blue: 0x4E / 255.0)),
        SchemeRGB(
            light: RGB(red: 0x4F / 255.0, green: 0x62 / 255.0, blue: 0x72 / 255.0),
            dark: RGB(red: 0xA8 / 255.0, green: 0xC0 / 255.0, blue: 0xCF / 255.0)),
        SchemeRGB(
            light: RGB(red: 0xA3 / 255.0, green: 0x16 / 255.0, blue: 0xB0 / 255.0),
            dark: RGB(red: 0xF5 / 255.0, green: 0x8C / 255.0, blue: 0xFF / 255.0))
    ]

    /// A speaker's color by number, from 1. A thirteenth starts over;
    /// nil is someone unknown.
    public static func speaker(_ number: Int?) -> Color {
        guard let number else { return .secondary }
        return speakerRGBs[max(0, number - 1) % speakerRGBs.count].dynamicColor
    }

    /// The system hues a status color keeps in dark mode.
    public enum SystemHue: Sendable {
        case orange, green, red

        #if os(macOS)
        var nsColor: NSColor {
            switch self {
            case .orange: return .systemOrange
            case .green: return .systemGreen
            case .red: return .systemRed
            }
        }
        #else
        var uiColor: UIColor {
            switch self {
            case .orange: return .systemOrange
            case .green: return .systemGreen
            case .red: return .systemRed
            }
        }
        #endif
    }

    /// A status color that draws `light` in light mode and the system hue in
    /// dark mode. It follows the window's appearance by itself, and in dark
    /// mode it keeps the system color's Increase Contrast step (#736 Q2).
    /// The light value already reaches 3:1, so it has no contrast step.
    static func darkerInLight(_ light: RGB, dark hue: SystemHue) -> Color {
        #if os(macOS)
        let lightColor = NSColor(srgbRed: light.red, green: light.green, blue: light.blue, alpha: 1)
        let darkColor = hue.nsColor
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
        })
        #else
        let lightColor = UIColor(red: light.red, green: light.green, blue: light.blue, alpha: 1)
        let darkColor = hue.uiColor
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? darkColor.resolvedColor(with: traits) : lightColor
        })
        #endif
    }
    public static let issueError = issueErrorRGB.dynamicColor
    /// `issue-error` on a surface that is always dark (the recording overlay).
    public static let issueErrorOnDark = issueErrorRGB.dark.color

    /// `fill-alert-warning` and `fill-alert-error`: a filled alert row with
    /// white text (the menu bar's permission and update rows). The darker
    /// values in both appearances, so white text stays readable (#736).
    public static let fillAlertWarning = issueWarningRGB.light.color
    public static let fillAlertError = issueErrorRGB.light.color

    /// `stroke-glass`: the 0.6 pt edge of a glass capsule (the note toolbar).
    public static let strokeGlass = SchemeTint(
        light: Tint(base: .primary, opacity: 0.10),
        dark: Tint(base: .white, opacity: 0.10)
    )
    /// `fill-toolbar-hover`: a round toolbar button under the pointer.
    public static let fillToolbarHover = SchemeTint(
        light: Tint(base: .primary, opacity: 0.07),
        dark: Tint(base: .white, opacity: 0.08)
    )
    /// `fill-pressed`: a capsule or toolbar button being pressed. The label
    /// color in both appearances, which tokens.json writes as black and white.
    public static let fillPressed = SchemeTint(
        light: Tint(base: .primary, opacity: 0.12),
        dark: Tint(base: .primary, opacity: 0.12)
    )

    /// `hairline-strong`: the 1 pt edge of a banner, an empty-state disc,
    /// and the work-status capsule. The label color in both appearances.
    public static let hairlineStrong = SchemeTint(
        light: Tint(base: .primary, opacity: 0.08),
        dark: Tint(base: .primary, opacity: 0.08)
    )

    /// `hairline`: the 1 pt edge of a settings card and a banner's row button.
    public static let hairline = SchemeTint(
        light: Tint(base: .primary, opacity: 0.06),
        dark: Tint(base: .primary, opacity: 0.06)
    )

    /// `fill-banner`: a notice or status banner's neutral surface.
    public static let fillBanner = SchemeTint(
        light: Tint(base: .primary, opacity: 0.045),
        dark: Tint(base: .primary, opacity: 0.045)
    )
    /// `fill-chip`: a quiet control's fill (the search field, a chip).
    public static let fillChip = SchemeTint(
        light: Tint(base: .primary, opacity: 0.06),
        dark: Tint(base: .primary, opacity: 0.06)
    )
    /// `fill-hover`: a note list row under the pointer.
    public static let fillHover = SchemeTint(
        light: Tint(base: .primary, opacity: 0.05),
        dark: Tint(base: .white, opacity: 0.03)
    )
    /// `fill-selected`: the open note's row.
    public static let fillSelected = SchemeTint(
        light: Tint(base: .primary, opacity: 0.08),
        dark: Tint(base: .white, opacity: 0.07)
    )
    /// `stroke-hover`: a note list row's edge under the pointer (0.5 pt).
    public static let strokeHover = SchemeTint(
        light: Tint(base: .primary, opacity: 0.08),
        dark: Tint(base: .white, opacity: 0.07)
    )
    /// `text-row-selected-title`: the selected note row's title (#628).
    public static let textRowSelectedTitle = SchemeTint(
        light: Tint(base: .primary, opacity: 1),
        dark: Tint(base: .white, opacity: 1)
    )
    /// `text-row-selected-meta`: the selected note row's date and badges;
    /// stronger under Increase Contrast (#628).
    public static let textRowSelectedMeta = SchemeTint(
        light: Tint(base: .primary, opacity: 0.55),
        dark: Tint(base: .white, opacity: 0.72)
    )
    /// `text-row-selected-preview`: the selected note row's preview (#628).
    public static let textRowSelectedPreview = SchemeTint(
        light: Tint(base: .primary, opacity: 0.72),
        dark: Tint(base: .white, opacity: 0.78)
    )
    /// `stroke-toolbar-hover`: a round note toolbar button's edge under the
    /// pointer (#628).
    public static let strokeToolbarHover = SchemeTint(
        light: Tint(base: .primary, opacity: 0.12),
        dark: Tint(base: .white, opacity: 0.16)
    )
    /// `fill-badge`: a note list row's badge ("Summary", "Audio only").
    public static let fillBadge = SchemeTint(
        light: Tint(base: .primary, opacity: 0.08),
        dark: Tint(base: .primary, opacity: 0.08)
    )
    /// `stroke-selected`: the open note row's edge (0.6 pt).
    public static let strokeSelected = SchemeTint(
        light: Tint(base: .primary, opacity: 0.12),
        dark: Tint(base: .white, opacity: 0.14)
    )
    /// `fill-empty-disc`: the neutral disc behind an empty state's glyph.
    public static let fillEmptyDisc = SchemeTint(
        light: Tint(base: .primary, opacity: 0.04),
        dark: Tint(base: .primary, opacity: 0.04)
    )
    /// `record-ring`: the 1 pt edge of the record button.
    public static let recordRing = SchemeTint(
        light: Tint(base: .white, opacity: 0.18),
        dark: Tint(base: .white, opacity: 0.18)
    )

    /// `accent-tint-selected`: a selected option card or row.
    public static let accentTintSelected = SchemeTint(
        light: Tint(base: .accent, opacity: 0.08),
        dark: Tint(base: .accent, opacity: 0.08)
    )
    /// `accent-stroke-selected`: the 1 pt edge of a selected model row.
    public static let accentStrokeSelected = SchemeTint(
        light: Tint(base: .accent, opacity: 0.3),
        dark: Tint(base: .accent, opacity: 0.3)
    )
    /// `accent-tint-arrived`: a note row for a moment after the note arrives.
    public static let accentTintArrived = SchemeTint(
        light: Tint(base: .accent, opacity: 0.14),
        dark: Tint(base: .accent, opacity: 0.14)
    )
    /// `accent-tint-nav`: the selected settings sidebar item.
    public static let accentTintNav = SchemeTint(
        light: Tint(base: .accent, opacity: 0.15),
        dark: Tint(base: .accent, opacity: 0.15)
    )
    /// `accent-highlight`: the open note's row while the list has keyboard focus.
    public static let accentHighlight = SchemeTint(
        light: Tint(base: .accent, opacity: 0.85),
        dark: Tint(base: .accent, opacity: 0.85)
    )

    /// Every tint by its token name.
    public static let tints: [(name: String, value: SchemeTint)] = [
        ("stroke-glass", strokeGlass),
        ("fill-toolbar-hover", fillToolbarHover),
        ("fill-pressed", fillPressed),
        ("hairline-strong", hairlineStrong),
        ("hairline", hairline),
        ("fill-banner", fillBanner),
        ("fill-chip", fillChip),
        ("fill-hover", fillHover),
        ("fill-selected", fillSelected),
        ("stroke-selected", strokeSelected),
        ("stroke-hover", strokeHover),
        ("text-row-selected-title", textRowSelectedTitle),
        ("text-row-selected-meta", textRowSelectedMeta),
        ("text-row-selected-preview", textRowSelectedPreview),
        ("stroke-toolbar-hover", strokeToolbarHover),
        ("fill-badge", fillBadge),
        ("fill-empty-disc", fillEmptyDisc),
        ("record-ring", recordRing),
        ("accent-tint-selected", accentTintSelected),
        ("accent-stroke-selected", accentStrokeSelected),
        ("accent-tint-arrived", accentTintArrived),
        ("accent-tint-nav", accentTintNav),
        ("accent-highlight", accentHighlight),
    ]
}

/// Named shadows. SwiftUI's `radius` is half the CSS blur in tokens.json.
public struct QuillShadow: Sendable, Equatable {
    public let opacity: Double
    public let radius: CGFloat
    public let x: CGFloat
    public let y: CGFloat

    /// `shadow-glass`: glass capsules (the note toolbar, the deletion notice).
    public static let glass = QuillShadow(opacity: 0.085, radius: 14, x: 0, y: 4)

    /// `shadow-status`: the work-status capsule over a note's text
    /// ("Retranscribing...", "Creating summary…").
    public static let status = QuillShadow(opacity: 0.12, radius: 8, x: 0, y: 2)

    /// `shadow-banner`: a notice or status banner.
    public static let banner = QuillShadow(opacity: 0.12, radius: 1.5, x: 0, y: 1)

    /// `shadow-record`: the record button, the same on both apps (#736 Q11).
    public static let record = QuillShadow(opacity: 0.28, radius: 8, x: 0, y: 3)

    /// `shadow-row-selected`: the open note's row, darker in dark mode.
    public static let rowSelected = QuillSchemeShadow(
        light: QuillShadow(opacity: 0.04, radius: 6, x: 0, y: 1),
        dark: QuillShadow(opacity: 0.08, radius: 6, x: 0, y: 1)
    )

    /// Every single-value shadow by its token name.
    public static let all: [(name: String, value: QuillShadow)] = [
        ("shadow-glass", glass),
        ("shadow-status", status),
        ("shadow-banner", banner),
        ("shadow-record", record),
    ]

    /// Every shadow with a value per appearance, by its token name.
    public static let schemeShadows: [(name: String, value: QuillSchemeShadow)] = [
        ("shadow-row-selected", rowSelected),
    ]
}

/// A named shadow with a value for each appearance.
public struct QuillSchemeShadow: Sendable, Equatable {
    public let light: QuillShadow
    public let dark: QuillShadow

    public func shadow(for colorScheme: ColorScheme) -> QuillShadow {
        colorScheme == .dark ? dark : light
    }
}

extension View {
    /// Draws a named black shadow.
    public func quillShadow(_ shadow: QuillShadow) -> some View {
        self.shadow(color: .black.opacity(shadow.opacity), radius: shadow.radius, x: shadow.x, y: shadow.y)
    }

    /// Draws a named black shadow for the given appearance.
    public func quillShadow(_ shadow: QuillSchemeShadow, colorScheme: ColorScheme) -> some View {
        quillShadow(shadow.shadow(for: colorScheme))
    }
}

/// Control sizes. Some differ per platform: the Mac is sized for a pointer,
/// the iPhone for a finger.
public enum QuillControlSize {
    /// `size-note-toolbar`: the floating note toolbar's height.
    public static let noteToolbar: CGFloat = 48
    /// `size-note-toolbar-button`: a note toolbar button. On the iPhone it is
    /// the minimum touch target and grows with Dynamic Type.
    public static let noteToolbarButtonMac: CGFloat = 36
    public static let noteToolbarButtonIPhone: CGFloat = 44

    #if os(macOS)
    public static let noteToolbarButton = noteToolbarButtonMac
    #else
    public static let noteToolbarButton = noteToolbarButtonIPhone
    #endif

    /// `size-note-tab`: the height of a note's Transcript or Summary tab,
    /// inside their track, where the system doesn't draw them. The iPhone's
    /// grows with Dynamic Type.
    public static let noteTabMac: CGFloat = 20
    public static let noteTabIPhone: CGFloat = touchMin

    #if os(macOS)
    public static let noteTab = noteTabMac
    #else
    public static let noteTab = noteTabIPhone
    #endif

    /// `size-status-progress`: the width of a work-status progress bar.
    public static let statusProgress: CGFloat = 200

    /// `size-touch-min`: the smallest touch target on the iPhone and iPad
    /// (Apple's 44 pt). Controls that grow with Dynamic Type start here.
    public static let touchMin: CGFloat = 44

    /// `size-note-row`: a note list row's height on the Mac. Both apps
    /// measure it from `NoteListRowHeightTemplate` (meta line, one title
    /// line, two preview lines) in QuillNoteUI; the Mac's fixed sizes give
    /// this value, and the iPhone's row grows with its text.
    public static let noteRow: CGFloat = 83

    /// `size-checkbox`: the round multi-selection checkbox. On the iPhone it
    /// grows with Dynamic Type from this size.
    public static let checkboxMac: CGFloat = 18
    public static let checkboxIPhone: CGFloat = 20

    /// `size-status-dot`: a note row's done, recording, or failed dot.
    public static let statusDot: CGFloat = 6

    /// `size-empty-disc`: the disc behind an empty state's glyph.
    public static let emptyDisc: CGFloat = 80

    /// `size-issue-disc`: the tinted disc behind an issue's glyph (the Mac's
    /// full issue page, the iPhone's empty transcript states).
    public static let issueDisc: CGFloat = 64

    /// `size-empty-disc-large`: the dashed disc of the empty state shown
    /// when there are no notes at all.
    public static let emptyDiscLarge: CGFloat = 96
    /// `size-empty-glyph`: the ultralight symbol inside `size-empty-disc`.
    public static let emptyGlyph: CGFloat = 30
    /// `size-empty-glyph-large`: the symbol inside `size-empty-disc-large`.
    public static let emptyGlyphLarge: CGFloat = 38
    /// `size-empty-detail-width`: the widest a standard empty state's
    /// explanation runs before it wraps.
    public static let emptyDetailWidth: CGFloat = 360

    /// `size-record-button`: the round record button. On the iPhone it grows
    /// with Dynamic Type from this size.
    public static let recordButtonMac: CGFloat = 44
    public static let recordButtonIPhone: CGFloat = 56

    /// `size-close`: a small round close or remove button (a close circle,
    /// the overlay stop button, a summary row's remove button). So far only
    /// the summary rows read it; the others move as their screens do. On
    /// the iPhone it is the touch minimum.
    public static let closeMac: CGFloat = 20
    public static let closeIPhone: CGFloat = touchMin

    /// `size-search-field`: the note list's search field height, the same
    /// as the sidebar's other header controls (`size-toolbar-control`). On
    /// the iPhone it is the touch minimum and grows with its text.
    public static let searchFieldMac: CGFloat = 26
    public static let searchFieldIPhone: CGFloat = touchMin

    /// `size-summary-bullet`: the dot before a summary row on the Mac.
    public static let summaryBullet: CGFloat = 4

    /// `size-summary-check`: the round check before a summary's action item.
    /// On the iPhone it grows with Dynamic Type from this size.
    public static let summaryCheckMac: CGFloat = 16
    public static let summaryCheckIPhone: CGFloat = 20

    #if os(macOS)
    public static let checkbox = checkboxMac
    public static let recordButton = recordButtonMac
    public static let close = closeMac
    public static let searchField = searchFieldMac
    public static let summaryCheck = summaryCheckMac
    #else
    public static let checkbox = checkboxIPhone
    public static let recordButton = recordButtonIPhone
    public static let close = closeIPhone
    public static let searchField = searchFieldIPhone
    public static let summaryCheck = summaryCheckIPhone
    #endif

    /// Every size this enum carries, by its token name (both platforms'
    /// values for a size that has two).
    public static let all: [(name: String, value: CGFloat)] = [
        ("size-note-toolbar", noteToolbar),
        ("size-note-toolbar-button", noteToolbarButtonMac),
        ("size-note-toolbar-button-iphone", noteToolbarButtonIPhone),
        ("size-note-tab", noteTabMac),
        ("size-note-tab-iphone", noteTabIPhone),
        ("size-status-progress", statusProgress),
        ("size-touch-min", touchMin),
        ("size-note-row", noteRow),
        ("size-checkbox", checkboxMac),
        ("size-checkbox-iphone", checkboxIPhone),
        ("size-status-dot", statusDot),
        ("size-empty-disc", emptyDisc),
        ("size-issue-disc", issueDisc),
        ("size-empty-disc-large", emptyDiscLarge),
        ("size-empty-glyph", emptyGlyph),
        ("size-empty-glyph-large", emptyGlyphLarge),
        ("size-empty-detail-width", emptyDetailWidth),
        ("size-record-button", recordButtonMac),
        ("size-record-button-iphone", recordButtonIPhone),
        ("size-close", closeMac),
        ("size-close-iphone", closeIPhone),
        ("size-search-field", searchFieldMac),
        ("size-search-field-iphone", searchFieldIPhone),
        ("size-summary-bullet", summaryBullet),
        ("size-summary-check", summaryCheckMac),
        ("size-summary-check-iphone", summaryCheckIPhone),
    ]
}

/// Screen layout sizes: the note screen's (#697), which `QuillNoteLayout` in
/// QuillNoteUI picks between by width class (the margins are steps of
/// `QuillSpacing`), and the Settings sidebar's (quill-universal-private#303).
public enum QuillLayoutSize {
    /// `size-sidebar-notes`: the note list's column when it sits beside the
    /// note: 280 on the Mac, 320 in a wide iPad window (quill-universal-private#306), where the
    /// rows are read and tapped at the iPhone's larger type and touch sizes.
    public static let sidebarNotesMac: CGFloat = 280
    public static let sidebarNotesIPhone: CGFloat = 320

    #if os(macOS)
    public static let sidebarNotes = sidebarNotesMac
    #else
    public static let sidebarNotes = sidebarNotesIPhone
    #endif
    /// `size-sidebar-settings`: the Settings sidebar: 180 in the Mac's
    /// Settings window and in the Settings sheet of a wide iPad window
    /// (quill-universal-private#303), whose pages are grouped lists.
    public static let sidebarSettingsMac: CGFloat = 180
    public static let sidebarSettingsIPhone: CGFloat = 180

    #if os(macOS)
    public static let sidebarSettings = sidebarSettingsMac
    #else
    public static let sidebarSettings = sidebarSettingsIPhone
    #endif
    /// `size-note-margin-compact`: a note's side margins in a compact
    /// column (an iPhone in portrait). `space-16`.
    public static let noteMarginCompact: CGFloat = 16
    /// `size-note-margin-regular`: a note's side margins in a regular or
    /// wide column. `space-24`.
    public static let noteMarginRegular: CGFloat = 24
    /// `size-note-body-max-width`: the widest a note's text runs in a
    /// regular or wide column; the text is centred in wider columns.
    public static let noteBodyMaxWidth: CGFloat = 680
    /// `size-summary-max-width`: the widest the Mac's Summary tab runs
    /// (#736 Q10 keeps it apart from the note body's 680).
    public static let summaryMaxWidth: CGFloat = 760
    /// `size-summary-bottom-inset`: room under the Mac's Summary tab so its
    /// last rows scroll clear of the floating note toolbar.
    public static let summaryBottomInset: CGFloat = 96

    /// Every size this enum carries, by its token name.
    public static let all: [(name: String, value: CGFloat)] = [
        ("size-sidebar-notes", sidebarNotesMac),
        ("size-sidebar-notes-iphone", sidebarNotesIPhone),
        ("size-sidebar-settings", sidebarSettingsMac),
        ("size-sidebar-settings-iphone", sidebarSettingsIPhone),
        ("size-note-margin-compact", noteMarginCompact),
        ("size-note-margin-regular", noteMarginRegular),
        ("size-note-body-max-width", noteBodyMaxWidth),
        ("size-summary-max-width", summaryMaxWidth),
        ("size-summary-bottom-inset", summaryBottomInset),
    ]
}

/// Named opacities, applied to a whole view or a fill.
public enum QuillOpacity {
    /// `opacity-status-wash`: the note's own background laid over its text
    /// while work will replace it, so the text stays readable underneath.
    public static let statusWash: Double = 0.35
    /// `opacity-surface-card`: a settings card's control-background fill on
    /// the Mac; the alpha of the `surface-card` color in tokens.json.
    public static let surfaceCard: Double = 0.5
    /// `opacity-summary-bullet`: the secondary color of a Mac summary row's
    /// dot.
    public static let summaryBullet: Double = 0.45

    /// `opacity-issue-disc`: an issue disc's tint, drawn in the issue's own
    /// color (`size-issue-disc`).
    public static let issueDisc: Double = 0.1
    /// `opacity-status-disc`: a note's state disc (recording, audio only),
    /// drawn in the state's color at `size-empty-disc` (#736 Q8).
    public static let statusDisc: Double = 0.08
    /// `opacity-status-glyph`: the symbol inside a state disc.
    public static let statusGlyph: Double = 0.75

    /// Every opacity this module carries, by its token name.
    public static let all: [(name: String, value: Double)] = [
        ("opacity-status-wash", statusWash),
        ("opacity-surface-card", surfaceCard),
        ("opacity-summary-bullet", summaryBullet),
        ("opacity-issue-disc", issueDisc),
        ("opacity-status-disc", statusDisc),
        ("opacity-status-glyph", statusGlyph),
    ]
}

/// Text styles. On the Mac a style is a fixed size; on the iPhone and iPad
/// it follows Dynamic Type from the text style docs/design-system/2-platforms.md
/// maps it to. `lineHeight` is the Mac's line box from tokens.json, kept so
/// the test can compare it: SwiftUI sets line spacing, not line height, so
/// `font` doesn't use it. `tracking` and `trackingIPhone` are the letter
/// spacing on each platform (`letterSpacing` and `letterSpacingIphone` in
/// tokens.json). `quillTextStyle(_:)` applies the font and this platform's
/// tracking, and scales a `scalesFromMacSize` style on iOS.
public struct QuillTypeStyle: Sendable, Equatable {
    /// The system text style an iOS style scales with.
    public enum DynamicStyle: Sendable, Equatable {
        case title
        case title3
        case body
        case callout
        case subheadline
        case footnote
        case caption
        case caption2

        public var textStyle: Font.TextStyle {
            switch self {
            case .title: return .title
            case .title3: return .title3
            case .body: return .body
            case .callout: return .callout
            case .subheadline: return .subheadline
            case .footnote: return .footnote
            case .caption: return .caption
            case .caption2: return .caption2
            }
        }
    }

    /// The typeface: the system font, or SF Mono.
    public enum Design: Sendable, Equatable {
        case `default`
        case monospaced

        public var fontDesign: Font.Design {
            switch self {
            case .default: return .default
            case .monospaced: return .monospaced
            }
        }
    }

    /// The Mac size in points.
    public let size: CGFloat
    /// The line box height tokens.json gives (size plus its default
    /// leading and any line spacing), for layout math. A text view doesn't
    /// read it: it draws `platformLineSpacing` on top of the font's own
    /// line height.
    public let lineHeight: CGFloat
    /// The CSS weight tokens.json uses, 100 to 900 in steps of 100.
    public let weight: Int
    public let dynamicStyle: DynamicStyle
    /// Digits all one width, for numbers that change in place (a percentage).
    public let monospacedDigits: Bool
    public let design: Design
    /// The Mac's letter spacing in points; 0 for none.
    public let tracking: CGFloat
    /// The iPhone's letter spacing in points.
    public let trackingIPhone: CGFloat
    /// On iOS the style keeps the Mac size and scales it with `dynamicStyle`
    /// instead of taking that text style's own size (the note detail's meta
    /// line). `font` can't scale a fixed size by itself and gives it
    /// unscaled, so such a style is drawn with `quillTextStyle(_:)`.
    public let scalesFromMacSize: Bool
    /// The Mac's extra space between lines in points; 0 for none.
    public let lineSpacing: CGFloat
    /// The iPhone's extra space between lines in points.
    public let lineSpacingIPhone: CGFloat
    /// The space after a paragraph in points, the same on both apps (#736
    /// Q6); 0 for none.
    public let paragraphSpacing: CGFloat

    public init(
        size: CGFloat,
        lineHeight: CGFloat,
        weight: Int,
        dynamicStyle: DynamicStyle,
        monospacedDigits: Bool = false,
        design: Design = .default,
        tracking: CGFloat = 0,
        trackingIPhone: CGFloat? = nil,
        scalesFromMacSize: Bool = false,
        lineSpacing: CGFloat = 0,
        lineSpacingIPhone: CGFloat? = nil,
        paragraphSpacing: CGFloat = 0
    ) {
        self.size = size
        self.lineHeight = lineHeight
        self.weight = weight
        self.dynamicStyle = dynamicStyle
        self.monospacedDigits = monospacedDigits
        self.design = design
        self.tracking = tracking
        self.trackingIPhone = trackingIPhone ?? tracking
        self.scalesFromMacSize = scalesFromMacSize
        self.lineSpacing = lineSpacing
        self.lineSpacingIPhone = lineSpacingIPhone ?? lineSpacing
        self.paragraphSpacing = paragraphSpacing
    }

    /// The SwiftUI weight for `weight`, or nil for a value that isn't one of
    /// the nine CSS weights.
    public var fontWeight: Font.Weight? {
        switch weight {
        case 100: return .ultraLight
        case 200: return .thin
        case 300: return .light
        case 400: return .regular
        case 500: return .medium
        case 600: return .semibold
        case 700: return .bold
        case 800: return .heavy
        case 900: return .black
        default: return nil
        }
    }

    public var font: Font {
        #if os(macOS)
        return font(size: size)
        #else
        if scalesFromMacSize { return font(size: size) }
        let font = Font.system(dynamicStyle.textStyle, design: design.fontDesign, weight: fontWeight ?? .regular)
        return monospacedDigits ? font.monospacedDigit() : font
        #endif
    }

    /// This platform's letter spacing.
    public var platformTracking: CGFloat {
        #if os(macOS)
        return tracking
        #else
        return trackingIPhone
        #endif
    }

    /// This platform's extra space between lines.
    public var platformLineSpacing: CGFloat {
        #if os(macOS)
        return lineSpacing
        #else
        return lineSpacingIPhone
        #endif
    }

    /// The space after a paragraph, which only a text view draws (an
    /// NSParagraphStyle); `quillTextStyle(_:)` can't apply it. The same on
    /// both apps.
    public var platformParagraphSpacing: CGFloat { paragraphSpacing }

    #if os(macOS)
    /// This style as an AppKit font, for a text view (the note title and
    /// the transcript editor), with its design and digits. A weight that
    /// isn't one of the nine CSS weights is regular, as in `font`.
    public var nsFont: NSFont {
        let nsWeight: NSFont.Weight
        switch fontWeight {
        case .ultraLight?: nsWeight = .ultraLight
        case .thin?: nsWeight = .thin
        case .light?: nsWeight = .light
        case .medium?: nsWeight = .medium
        case .semibold?: nsWeight = .semibold
        case .bold?: nsWeight = .bold
        case .heavy?: nsWeight = .heavy
        case .black?: nsWeight = .black
        default: nsWeight = .regular
        }
        if design == .monospaced {
            return NSFont.monospacedSystemFont(ofSize: size, weight: nsWeight)
        }
        if monospacedDigits {
            return NSFont.monospacedDigitSystemFont(ofSize: size, weight: nsWeight)
        }
        return NSFont.systemFont(ofSize: size, weight: nsWeight)
    }
    #endif

    /// The paragraph style for a text view that draws this style (the
    /// transcript editors), with this platform's line and paragraph spacing.
    /// Every line is `lineHeight` tall: pass the drawing font's own line
    /// height. Without it a line takes the height of the font that draws
    /// it, so a line of Korean, drawn in a fallback font with a shorter
    /// line, sits closer than an empty or Latin line, and typing into an
    /// empty line pulls the text below it up.
    public func textViewParagraphStyle(lineHeight: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        style.lineSpacing = platformLineSpacing
        style.paragraphSpacing = platformParagraphSpacing
        return style
    }

    /// This style at a given size, for a view that scales the size itself.
    public func font(size: CGFloat) -> Font {
        let font = Font.system(size: size, weight: fontWeight ?? .regular, design: design.fontDesign)
        return monospacedDigits ? font.monospacedDigit() : font
    }

    /// `note-title`: the note detail's editable title.
    public static let noteTitle = QuillTypeStyle(
        size: 28, lineHeight: 34, weight: 700, dynamicStyle: .title,
        lineSpacingIPhone: 3
    )
    /// `empty-title`: an empty state's title, and the work status shown
    /// alone in the middle of a note with no text yet.
    public static let emptyTitle = QuillTypeStyle(size: 15, lineHeight: 20, weight: 600, dynamicStyle: .subheadline)
    /// `empty-hero-title`: the empty state shown when there are no notes at
    /// all, with `size-empty-disc-large`.
    public static let emptyHeroTitle = QuillTypeStyle(size: 18, lineHeight: 23, weight: 600, dynamicStyle: .title3)
    /// `row-title`: a note list row's title.
    public static let rowTitle = QuillTypeStyle(
        size: 13, lineHeight: 16, weight: 600, dynamicStyle: .subheadline
    )
    /// `transcript`: a note's transcript text. Both apps use the Mac's line
    /// spacing 5 and paragraph spacing 6 (#736 Q6). The paragraph spacing
    /// reaches the screen only through each app's text view, which reads
    /// `platformParagraphSpacing`.
    public static let transcript = QuillTypeStyle(
        size: 15, lineHeight: 23, weight: 400, dynamicStyle: .subheadline,
        lineSpacing: 5, paragraphSpacing: 6
    )
    /// `callout`: a notice's or banner's detail line. On iOS it scales from
    /// `.caption`, like `banner-title`, so a banner's detail stays the size
    /// of its title (#744). An empty state's detail is `empty-detail`.
    public static let callout = QuillTypeStyle(size: 12, lineHeight: 15, weight: 400, dynamicStyle: .caption)
    /// `empty-detail`: an empty state's or an issue page's explanation under
    /// its `empty-title`. The Mac size is `callout`'s; on iOS it follows
    /// `.subheadline`, a step under the title's weight, where a banner's
    /// detail (`callout`) stays the size of its title.
    public static let emptyDetail = QuillTypeStyle(
        size: callout.size, lineHeight: callout.lineHeight, weight: callout.weight, dynamicStyle: .subheadline
    )
    /// `empty-hero-detail`: the explanation under `empty-hero-title`.
    public static let emptyHeroDetail = QuillTypeStyle(size: 13, lineHeight: 16, weight: 400, dynamicStyle: .subheadline)
    /// `empty-quiet-title`: an empty transcript's one line ("No content"),
    /// drawn without a detail.
    public static let emptyQuietTitle = QuillTypeStyle(size: 14, lineHeight: 18, weight: 400, dynamicStyle: .subheadline)
    /// `row-preview`: a note list row's two-line preview.
    public static let rowPreview = QuillTypeStyle(size: 11.5, lineHeight: 15, weight: 400, dynamicStyle: .subheadline)
    /// `banner-title`: a notice or status banner's title.
    public static let bannerTitle = QuillTypeStyle(size: 12, lineHeight: 15, weight: 600, dynamicStyle: .caption)
    /// `meta-label`: a note list row's date (shown uppercase).
    public static let metaLabel = QuillTypeStyle(size: 10, lineHeight: 13, weight: 600, dynamicStyle: .caption2, tracking: 0.4)
    /// `badge-label`: a note list row's badge ("Summary", "Audio only").
    public static let badgeLabel = QuillTypeStyle(size: 10, lineHeight: 13, weight: 600, dynamicStyle: .caption2)
    /// `meta-mono`: the date on the note detail's meta line (shown uppercase).
    public static let metaMono = QuillTypeStyle(
        size: 10, lineHeight: 13, weight: 400, dynamicStyle: .caption2,
        design: .monospaced, tracking: 0.5, scalesFromMacSize: true
    )
    /// `meta-chip-mono`: a chip on the note detail's meta line (transcription
    /// method, language).
    public static let metaChipMono = QuillTypeStyle(
        size: 10, lineHeight: 13, weight: 500, dynamicStyle: .caption2,
        design: .monospaced, scalesFromMacSize: true
    )
    /// `status-title`: the work status over a note's text ("Retranscribing...").
    public static let statusTitle = QuillTypeStyle(size: 13, lineHeight: 16, weight: 600, dynamicStyle: .subheadline)
    /// `status-percent`: the percentage beside a work status's progress bar.
    public static let statusPercent = QuillTypeStyle(
        size: 13, lineHeight: 16, weight: 400, dynamicStyle: .subheadline, monospacedDigits: true
    )
    /// `status-detail`: why work is waiting or paused, under its title.
    public static let statusDetail = QuillTypeStyle(size: 12, lineHeight: 15, weight: 400, dynamicStyle: .footnote)

    /// `body`: a settings row's label (the Mac's `.body`, 13). iOS follows
    /// `.body`, the list rows' own size.
    public static let body = QuillTypeStyle(size: 13, lineHeight: 16, weight: 400, dynamicStyle: .body)
    /// `caption`: a settings row's second line and a settings help line (the
    /// Mac's `.caption`, 10). iOS follows `.footnote`, the size of a list
    /// section's footer.
    public static let caption = QuillTypeStyle(size: 10, lineHeight: 13, weight: 400, dynamicStyle: .footnote)

    /// `summary-section-title`: a summary section's heading ("Overview",
    /// "Key Points"). The Mac's `.title3` Semibold (15); iOS follows
    /// `.title3` (#736 Q1).
    public static let summarySectionTitle = QuillTypeStyle(
        size: 15, lineHeight: 20, weight: 600, dynamicStyle: .title3
    )

    /// Every style this module carries, by its token name.
    public static let all: [(name: String, value: QuillTypeStyle)] = [
        ("note-title", noteTitle),
        ("empty-hero-title", emptyHeroTitle),
        ("empty-title", emptyTitle),
        ("row-title", rowTitle),
        ("transcript", transcript),
        ("callout", callout),
        ("empty-detail", emptyDetail),
        ("empty-hero-detail", emptyHeroDetail),
        ("empty-quiet-title", emptyQuietTitle),
        ("row-preview", rowPreview),
        ("banner-title", bannerTitle),
        ("meta-label", metaLabel),
        ("badge-label", badgeLabel),
        ("meta-mono", metaMono),
        ("meta-chip-mono", metaChipMono),
        ("status-title", statusTitle),
        ("status-percent", statusPercent),
        ("status-detail", statusDetail),
        ("summary-section-title", summarySectionTitle),
        ("body", body),
        ("caption", caption),
    ]
}

/// Draws text in a `QuillTypeStyle`: its font, this platform's tracking
/// and line spacing, and on iOS a `scalesFromMacSize` style's size scaled
/// with Dynamic Type. Paragraph spacing is a text view's, not SwiftUI
/// text's, so a view that needs it reads `platformParagraphSpacing`.
public struct QuillTextStyleModifier: ViewModifier {
    let style: QuillTypeStyle
    @ScaledMetric private var scaledSize: CGFloat

    public init(_ style: QuillTypeStyle) {
        self.style = style
        _scaledSize = ScaledMetric(wrappedValue: style.size, relativeTo: style.dynamicStyle.textStyle)
    }

    public func body(content: Content) -> some View {
        #if os(macOS)
        let font = style.font
        #else
        let font = style.scalesFromMacSize ? style.font(size: scaledSize) : style.font
        #endif
        // A style with no line spacing of its own keeps what the view
        // around it set.
        let lineSpacing = style.platformLineSpacing
        return content.font(font).kerning(style.platformTracking)
            .transformEnvironment(\.lineSpacing) { if lineSpacing > 0 { $0 = lineSpacing } }
    }
}

extension View {
    /// Draws text in a named type style (see `QuillTextStyleModifier`).
    public func quillTextStyle(_ style: QuillTypeStyle) -> some View {
        modifier(QuillTextStyleModifier(style))
    }
}

/// Where a layout changes with the width it has (#697). A layout reads the
/// width of what it arranges, not the device: whether the note list sits
/// beside the note is decided from the window's (scene's) width, and a view
/// inside one column decides from that column's width. The iPhone Duo
/// crosses `regular` when it unfolds, and an iPad window crosses both as
/// Split View and Stage Manager resize it. `QuillWidthClass` in QuillNoteUI
/// turns a width into a class.
public enum QuillBreakpoint {
    /// `breakpoint-regular`: from here a layout has room for more than one
    /// phone column. Every iPhone in portrait and the iPhone Duo folded sit
    /// below it; the Duo unfolded and an iPad mini in portrait sit above it.
    public static let regular: CGFloat = 600
    /// `breakpoint-wide`: a window with room for the note list beside the
    /// note, as on the Mac: its 280 pt list plus its narrowest 520 pt note
    /// (the Mac note window's 800 pt minimum width).
    public static let wide: CGFloat = 800

    /// Every breakpoint by its token name, smallest first.
    public static let scale: [(name: String, value: CGFloat)] = [
        ("breakpoint-regular", regular),
        ("breakpoint-wide", wide),
    ]
}

/// A named animation curve (#736 step 10): one name per kind of
/// transition, at today's value. Reduce Motion is applied by each app
/// (the Mac's `QuillMotion.animation(_:reduceMotion:)`).
public struct QuillCurve: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case easeInOut
        case easeOut
        case easeIn
        case linear
        /// A spring; `duration` is its response.
        case spring(dampingFraction: Double, blendDuration: Double)
        /// A cubic Bézier timing curve through (x1, y1) and (x2, y2).
        case timingCurve(Double, Double, Double, Double)
    }

    public let kind: Kind
    /// Seconds; a spring's response.
    public let duration: Double

    public init(_ kind: Kind, duration: Double) {
        self.kind = kind
        self.duration = duration
    }

    public var animation: Animation {
        switch kind {
        case .easeInOut: return .easeInOut(duration: duration)
        case .easeOut: return .easeOut(duration: duration)
        case .easeIn: return .easeIn(duration: duration)
        case .linear: return .linear(duration: duration)
        case let .spring(damping, blend):
            return .spring(response: duration, dampingFraction: damping, blendDuration: blend)
        case let .timingCurve(x1, y1, x2, y2):
            return .timingCurve(x1, y1, x2, y2, duration: duration)
        }
    }

    /// `motion-press`: a button pressed or hovered, and a label swapping in
    /// place (the overlay's elapsed time).
    public static let press = QuillCurve(.easeInOut, duration: 0.12)
    /// `motion-standard`: a settings or setup state change, the menu-bar
    /// checkmark.
    public static let standard = QuillCurve(.easeInOut, duration: 0.2)
    /// `motion-reveal`: something appearing in a note: a toast, folded
    /// notices opening, the summary deletion capsule, the work status over
    /// the text.
    public static let reveal = QuillCurve(.easeOut, duration: 0.16)
    /// `motion-conceal`: a toast going away.
    public static let conceal = QuillCurve(.easeIn, duration: 0.16)
    /// `motion-hover-reveal`: a control that shows while the pointer is over
    /// it (the overlay's degraded-capture notice).
    public static let hoverReveal = QuillCurve(.easeOut, duration: 0.14)
    /// `motion-scroll-to-row`: the note list scrolling the next row into
    /// view.
    public static let scrollToRow = QuillCurve(.easeOut, duration: 0.12)
    /// `motion-arrival`: a new note row sliding into the list.
    public static let arrival = QuillCurve(.easeOut, duration: 0.28)
    /// `motion-arrival-fade`: a new row's highlight fading after it lands.
    public static let arrivalFade = QuillCurve(.easeOut, duration: 0.6)
    /// `motion-overlay-state`: the recording overlay changing state.
    public static let overlayState = QuillCurve(.spring(dampingFraction: 0.8, blendDuration: 0), duration: 0.28)
    /// `motion-overlay-spinner-in`: the overlay's longer-wait spinner
    /// appearing.
    public static let overlaySpinnerIn = QuillCurve(.easeInOut, duration: 0.18)
    /// `motion-initializing-dots`: the overlay's three dots taking turns.
    public static let initializingDots = QuillCurve(.easeInOut, duration: 0.4)
    /// `motion-waveform-bar`: a waveform bar following the level. Its
    /// response runs from 0.18 at the center to 0.24 at the edges
    /// (`waveformBar(response:)`), each bar 0.01 s later than the one inside.
    public static let waveformBarDamping = 0.88
    public static func waveformBar(response: Double) -> QuillCurve {
        QuillCurve(.spring(dampingFraction: waveformBarDamping, blendDuration: 0), duration: response)
    }
    /// `motion-meeting-reminder`: the meeting reminder resizing between
    /// its phases.
    public static let meetingReminder = QuillCurve(.spring(dampingFraction: 0.88, blendDuration: 0.08), duration: 0.28)
    /// `motion-setup-choice`: the setup screen's processing choice
    /// changing.
    public static let setupChoice = QuillCurve(.spring(dampingFraction: 1, blendDuration: 0), duration: 0.35)
    /// `motion-setup-rise`: a setup step's picture, title, and content
    /// rising into place one after another (#1029).
    public static let setupRise = QuillCurve(.timingCurve(0.2, 0.8, 0.2, 1), duration: 0.7)
    /// `motion-note-tab`: the pill sliding to a note's other tab.
    public static let noteTab = QuillCurve(.spring(dampingFraction: 0.8, blendDuration: 0), duration: 0.32)
    /// `motion-comparison-push`: a Keep/Use choice pushing the other side
    /// away.
    public static let comparisonPush = QuillCurve(.timingCurve(0.2, 0.8, 0.2, 1), duration: 0.55)
    /// `motion-comparison-fold`: the Keep/Use comparison's titles going away
    /// before the chosen side moves up to where they were.
    public static let comparisonFold = QuillCurve(.easeOut, duration: 0.1)
    /// `motion-comparison-settle`: the Keep/Use choice under Reduce Motion,
    /// a short fade in place of the push.
    public static let comparisonSettle = QuillCurve(.easeOut, duration: 0.2)
    /// `motion-spinner-row`: one turn of a note row's processing ring
    /// (repeats).
    public static let spinnerRow = QuillCurve(.linear, duration: 0.75)
    /// `motion-spinner-overlay`: one turn of the overlay's ring (repeats).
    public static let spinnerOverlay = QuillCurve(.linear, duration: 0.8)

    /// Every fixed curve with its tokens.json name. The waveform bar's
    /// response depends on the bar, so only its damping is listed there.
    public static let all: [(name: String, curve: QuillCurve)] = [
        ("motion-press", press),
        ("motion-standard", standard),
        ("motion-reveal", reveal),
        ("motion-conceal", conceal),
        ("motion-hover-reveal", hoverReveal),
        ("motion-scroll-to-row", scrollToRow),
        ("motion-arrival", arrival),
        ("motion-arrival-fade", arrivalFade),
        ("motion-overlay-state", overlayState),
        ("motion-overlay-spinner-in", overlaySpinnerIn),
        ("motion-initializing-dots", initializingDots),
        ("motion-meeting-reminder", meetingReminder),
        ("motion-setup-choice", setupChoice),
        ("motion-setup-rise", setupRise),
        ("motion-note-tab", noteTab),
        ("motion-comparison-push", comparisonPush),
        ("motion-comparison-fold", comparisonFold),
        ("motion-comparison-settle", comparisonSettle),
        ("motion-spinner-row", spinnerRow),
        ("motion-spinner-overlay", spinnerOverlay),
    ]
}
