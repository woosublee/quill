import AppKit
import Foundation
import QuillDesignTokens

/// Keeps the shared QuillDesignTokens module and docs/design-system/tokens.json
/// in step for the tokens the module carries: the spacing, radius, and
/// breakpoint scales, the issue colors, the tints (label, white, and accent
/// based), the shadows (single and per appearance), the opacities, the text
/// styles, and the control and layout sizes. The
/// scales fail on a token added, removed or changed on either side; the
/// other families fail when a Swift token is missing from tokens.json or
/// differs from it.
@main
struct QuillDesignTokensTests {
    static func main() {
        let tokens = loadTokens()
        testNoHardCodedBlueInAppViews()
        testSingleChoiceRowsUseOptionRow()
        testNoRetiredOffScaleValuesInViews()
        testSettingsPagesHaveNoPageTitle()
        testSpacingMatchesTokensFile(tokens)
        testRadiusMatchesTokensFile(tokens)
        testIssueColorsMatchTokensFile(tokens)
        testIssueWarningFollowsAppearance()
        testNoteSurfaceMatchesTokensFile(tokens)
        testTintsMatchTokensFile(tokens)
        testShadowsMatchTokensFile(tokens)
        testControlSizesMatchTokensFile(tokens)
        testBreakpointsMatchTokensFile(tokens)
        testOpacitiesMatchTokensFile(tokens)
        testMotionMatchesTokensFile(tokens)
        testNoAnimationLiteralsInViews()
        testNoTextUnderTenPoints()
        testTypeStylesMatchTokensFile(tokens)
        testLayoutSizesMatchTokensFile(tokens)
        print("QuillDesignTokensTests passed")
    }

    private static func loadTokens() -> [String: Any] {
        let url = URL(fileURLWithPath: "docs/design-system/tokens.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            preconditionFailure("Run from the repository root: docs/design-system/tokens.json is missing or invalid")
        }
        return object
    }

    /// `name -> points` for a family's tokens. Every value must be in `px`,
    /// so a token in another unit fails instead of being skipped.
    private static func lengths(_ tokens: [String: Any], family: String) -> [String: Double] {
        let entries = (tokens[family] as? [String: Any])?["tokens"] as? [[String: Any]] ?? []
        precondition(!entries.isEmpty, "tokens.json has no \(family) tokens")
        var result: [String: Double] = [:]
        for entry in entries {
            let name = entry["name"] as? String ?? "?"
            let raw = entry["value"] as? String ?? ""
            guard raw.hasSuffix("px"), let value = Double(raw.dropLast(2)) else {
                preconditionFailure("\(family) token \(name) has value \(raw); QuillDesignTokens only reads px")
            }
            result[name] = value
        }
        return result
    }

    private static func assertSame(_ swift: [String: Double], _ file: [String: Double], _ label: String) {
        let missingInSwift = Set(file.keys).subtracting(swift.keys).sorted()
        let missingInFile = Set(swift.keys).subtracting(file.keys).sorted()
        let different = file.keys.filter { swift[$0] != nil && swift[$0] != file[$0] }.sorted()
            .map { "\($0): Swift \(swift[$0]!) vs tokens.json \(file[$0]!)" }
        precondition(
            missingInSwift.isEmpty && missingInFile.isEmpty && different.isEmpty,
            "\(label) drifted. Missing in Swift: \(missingInSwift). Missing in tokens.json: \(missingInFile). Different: \(different)"
        )
    }

    private static func testSpacingMatchesTokensFile(_ tokens: [String: Any]) {
        let swift = Dictionary(uniqueKeysWithValues: QuillSpacing.scale.map { ($0.name, Double($0.value)) })
        assertSame(swift, lengths(tokens, family: "spacing"), "QuillSpacing")
    }

    /// The capsule radius is a shape (`Capsule()`), not a number, in Swift, so
    /// it is unit-checked with the rest but left out of the comparison.
    private static func testRadiusMatchesTokensFile(_ tokens: [String: Any]) {
        var file = lengths(tokens, family: "radius")
        guard file.removeValue(forKey: "radius-capsule") != nil else {
            preconditionFailure("tokens.json has no radius-capsule token")
        }
        let swift = Dictionary(uniqueKeysWithValues: QuillRadius.scale.map { ($0.name, Double($0.value)) })
        assertSame(swift, file, "QuillRadius")
    }

    /// `issue-warning` draws the dark amber in light mode and the muted amber
    /// in dark mode, from one color (#736 Q2).
    private static func testIssueWarningFollowsAppearance() {
        let color = NSColor(QuillColor.issueWarning)
        func resolved(_ name: NSAppearance.Name) -> String {
            var hex = ""
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                let c = color.usingColorSpace(.sRGB)!
                hex = String(format: "#%02x%02x%02x", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
            }
            return hex
        }
        precondition(resolved(.aqua) == "#c47318", "issue-warning light is \(resolved(.aqua))")
        precondition(resolved(.darkAqua) == "#f2b35c", "issue-warning dark is \(resolved(.darkAqua))")
        let errorColor = NSColor(QuillColor.issueError)
        var errorLight = "", errorDark = ""
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
            let c = errorColor.usingColorSpace(.sRGB)!
            errorLight = String(format: "#%02x%02x%02x", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
        }
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
            let c = errorColor.usingColorSpace(.sRGB)!
            errorDark = String(format: "#%02x%02x%02x", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
        }
        precondition(errorLight == "#d70015", "issue-error light is \(errorLight)")
        precondition(errorDark == "#ff7a70", "issue-error dark is \(errorDark)")
        // status-processing and status-done: the darker value in light mode,
        // the system color in dark mode (#736 Q2).
        for (name, token, lightHex, system) in [
            ("status-processing", QuillColor.statusProcessing, "#b95000", NSColor.systemOrange),
            ("status-done", QuillColor.statusDone, "#1f7a36", NSColor.systemGreen),
        ] {
            let color = NSColor(token)
            func hex(_ c: NSColor, in appearance: NSAppearance.Name) -> String {
                var value = ""
                NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                    let s = c.usingColorSpace(.sRGB)!
                    value = String(format: "#%02x%02x%02x", Int((s.redComponent * 255).rounded()), Int((s.greenComponent * 255).rounded()), Int((s.blueComponent * 255).rounded()))
                }
                return value
            }
            precondition(hex(color, in: .aqua) == lightHex, "\(name) light is \(hex(color, in: .aqua))")
            precondition(hex(color, in: .darkAqua) == hex(system, in: .darkAqua), "\(name) dark is not the system color")
        }
    }

    /// Each theme declared in color.themes holds the issue color QuillColor
    /// draws in that appearance (issue-warning differs per theme, #736 Q2).
    private static func testIssueColorsMatchTokensFile(_ tokens: [String: Any]) {
        let color = tokens["color"] as? [String: Any]
        let entries = color?["tokens"] as? [[String: Any]] ?? []
        let themeIDs = Set((color?["themes"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String })
        precondition(!themeIDs.isEmpty, "tokens.json has no color themes")
        var perTheme: [(String, (String) -> QuillColor.RGB)] = [
            ("issue-warning", { $0 == "dark" ? QuillColor.issueWarningRGB.dark : QuillColor.issueWarningRGB.light }),
            ("issue-error", { $0 == "dark" ? QuillColor.issueErrorRGB.dark : QuillColor.issueErrorRGB.light }),
            ("fill-alert-warning", { _ in QuillColor.issueWarningRGB.light }),
            ("fill-alert-error", { _ in QuillColor.issueErrorRGB.light }),
            ("status-processing", { $0 == "dark" ? QuillColor.statusProcessingRGB.dark : QuillColor.statusProcessingRGB.light }),
            ("status-done", { $0 == "dark" ? QuillColor.statusDoneRGB.dark : QuillColor.statusDoneRGB.light }),
        ]
        // Apart, for compilers that can't type-check it in one expression.
        for (index, rgb) in QuillColor.speakerRGBs.enumerated() {
            perTheme.append(("speaker-\(index + 1)", { theme in theme == "dark" ? rgb.dark : rgb.light }))
        }
        precondition(QuillColor.speakerRGBs.count == 12, "one for each NoteSpeakerColor name")
        for (name, rgbFor) in perTheme {
            let entry = entries.first { $0["name"] as? String == name }
            guard let themes = entry?["value"] as? [String: String], !themes.isEmpty else {
                preconditionFailure("tokens.json has no per-theme value for \(name)")
            }
            precondition(
                Set(themes.keys) == themeIDs,
                "\(name) has themes \(themes.keys.sorted()) but color.themes is \(themeIDs.sorted())"
            )
            for (theme, value) in themes.sorted(by: { $0.key < $1.key }) {
                let expected = hexString(rgbFor(theme))
                precondition(
                    value.lowercased() == expected,
                    "\(name) (\(theme)) is \(value) in tokens.json but \(expected) in QuillColor"
                )
            }
        }
    }

    /// The page backgrounds: the iPhone's opaque page colors match
    /// `surface-page-iphone`; `surface-note` is the Mac's system text
    /// background, which tokens.json writes as `surface-text`'s values, and
    /// iOS draws the same values for an open note (#697).
    private static func testNoteSurfaceMatchesTokensFile(_ tokens: [String: Any]) {
        let entries = (tokens["color"] as? [String: Any])?["tokens"] as? [[String: Any]] ?? []
        func themes(_ name: String) -> [String: String] {
            guard let value = entries.first(where: { $0["name"] as? String == name })?["value"] as? [String: String] else {
                preconditionFailure("tokens.json has no per-theme value for \(name)")
            }
            return value
        }
        let iPhone = themes("surface-page-iphone")
        precondition(iPhone["light"]?.lowercased() == hexString(QuillColor.surfacePageIPhone.light), "surface-page-iphone light")
        precondition(iPhone["dark"]?.lowercased() == hexString(QuillColor.surfacePageIPhone.dark), "surface-page-iphone dark")
        precondition(themes("surface-note") == themes("surface-text"), "surface-note on the Mac is the system text background")
        let note = themes("surface-note")
        precondition(note["light"]?.lowercased() == hexString(QuillColor.surfaceNoteIPhone.light), "surface-note light on iOS")
        precondition(note["dark"]?.lowercased() == hexString(QuillColor.surfaceNoteIPhone.dark), "surface-note dark on iOS")
        let sidebar = themes("surface-sidebar-iphone")
        precondition(sidebar["light"]?.lowercased() == hexString(QuillColor.surfaceSidebarIPhone.light), "surface-sidebar-iphone light")
        precondition(sidebar["dark"]?.lowercased() == hexString(QuillColor.surfaceSidebarIPhone.dark), "surface-sidebar-iphone dark")
        // The iPad's list column sits a step apart from the note page (quill-universal-private#306):
        // darker in light mode, lighter in dark mode, like the Mac's sidebar.
        func luminance(_ rgb: QuillColor.RGB) -> Double {
            func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue)
        }
        precondition(luminance(QuillColor.surfaceSidebarIPhone.light) < luminance(QuillColor.surfaceNoteIPhone.light), "the light list column is darker than the note")
        precondition(luminance(QuillColor.surfaceSidebarIPhone.dark) > luminance(QuillColor.surfaceNoteIPhone.dark), "the dark list column is lighter than the note")
    }

    /// Each tint's opacity matches the token's alpha in both themes. A white
    /// tint needs a white token; `primary` is the label color, which
    /// tokens.json writes as black in light and white in dark. On the Mac the
    /// label color is itself about 85% opaque, so these draw a little lighter
    /// than the rgba() values; tokens.json's hex and rgba values are
    /// approximations of the system colors (its meta note). An `accent` tint
    /// needs the `accent` token's color in that theme.
    private static func testTintsMatchTokensFile(_ tokens: [String: Any]) {
        let entries = (tokens["color"] as? [String: Any])?["tokens"] as? [[String: Any]] ?? []
        guard let accent = entries.first(where: { $0["name"] as? String == "accent" })?["value"] as? [String: String],
              let accentLight = accent["light"].flatMap(hexRGB), let accentDark = accent["dark"].flatMap(hexRGB) else {
            preconditionFailure("tokens.json has no light and dark hex for accent")
        }
        let names = QuillColor.tints.map(\.name)
        precondition(Set(names).count == names.count, "a tint is listed twice")
        for (name, tint) in QuillColor.tints {
            guard let themes = entries.first(where: { $0["name"] as? String == name })?["value"] as? [String: String],
                  let light = themes["light"].flatMap(rgba), let dark = themes["dark"].flatMap(rgba) else {
                preconditionFailure("tokens.json has no light and dark rgba() for \(name)")
            }
            for (theme, value, expected) in [("light", tint.light, light), ("dark", tint.dark, dark)] {
                precondition(abs(value.opacity - expected.alpha) < 0.0001, "\(name) (\(theme)) opacity \(value.opacity) vs tokens.json \(expected.alpha)")
                let isWhite = expected.rgb == [255, 255, 255]
                let isBlack = expected.rgb == [0, 0, 0]
                switch value.base {
                case .white: precondition(isWhite, "\(name) (\(theme)) is white in Swift but \(expected.rgb) in tokens.json")
                case .primary: precondition(theme == "light" ? isBlack : isWhite, "\(name) (\(theme)) is the label color but \(expected.rgb) in tokens.json")
                case .accent:
                    let accentRGB = theme == "light" ? accentLight : accentDark
                    precondition(expected.rgb == accentRGB, "\(name) (\(theme)) is the accent color but \(expected.rgb) in tokens.json")
                }
            }
        }
    }

    private static func hexRGB(_ value: String) -> [Int]? {
        guard value.hasPrefix("#"), value.count == 7, let number = Int(value.dropFirst(), radix: 16) else { return nil }
        return [(number >> 16) & 0xff, (number >> 8) & 0xff, number & 0xff]
    }

    private static func rgba(_ value: String) -> (rgb: [Int], alpha: Double)? {
        let trimmed = value.replacingOccurrences(of: " ", with: "")
        guard trimmed.hasPrefix("rgba("), trimmed.hasSuffix(")") else { return nil }
        let parts = trimmed.dropFirst(5).dropLast().split(separator: ",").map(String.init)
        guard parts.count == 4, let alpha = Double(parts[3]) else { return nil }
        let rgb = parts[0..<3].compactMap { Int($0) }
        return rgb.count == 3 ? (rgb, alpha) : nil
    }

    /// `0 4px 28px rgba(0, 0, 0, 0.085)`: SwiftUI's radius is half the CSS blur.
    /// A single shadow is one string; a per-appearance shadow is a light and
    /// a dark string.
    private static func testShadowsMatchTokensFile(_ tokens: [String: Any]) {
        let entries = (tokens["shadow"] as? [String: Any])?["tokens"] as? [[String: Any]] ?? []
        func value(_ name: String) -> Any? { entries.first(where: { $0["name"] as? String == name })?["value"] }
        let names = QuillShadow.all.map(\.name) + QuillShadow.schemeShadows.map(\.name)
        precondition(Set(names).count == names.count, "a shadow is listed twice")
        for (name, shadow) in QuillShadow.all {
            guard let raw = value(name) as? String else {
                preconditionFailure("tokens.json has no single shadow value for \(name)")
            }
            assertShadow(shadow, raw, name)
        }
        for (name, shadow) in QuillShadow.schemeShadows {
            guard let themes = value(name) as? [String: String], let light = themes["light"], let dark = themes["dark"] else {
                preconditionFailure("tokens.json has no light and dark shadow for \(name)")
            }
            assertShadow(shadow.light, light, "\(name) (light)")
            assertShadow(shadow.dark, dark, "\(name) (dark)")
            precondition(shadow.shadow(for: .dark) == shadow.dark && shadow.shadow(for: .light) == shadow.light, "\(name) picks by appearance")
        }
    }

    private static func assertShadow(_ shadow: QuillShadow, _ value: String, _ name: String) {
        guard let open = value.range(of: "rgba(")?.lowerBound, let color = rgba(String(value[open...])) else {
            preconditionFailure("\(name) is \(value); expected x y blur rgba()")
        }
        let lengths = value[..<open].split(separator: " ").map { Double($0.replacingOccurrences(of: "px", with: "")) }
        guard lengths.count == 3, let x = lengths[0], let y = lengths[1], let blur = lengths[2] else {
            preconditionFailure("\(name) is \(value); expected x y blur rgba()")
        }
        precondition(color.rgb == [0, 0, 0], "\(name) is drawn black")
        precondition(abs(shadow.opacity - color.alpha) < 0.0001, "\(name) opacity")
        precondition(Double(shadow.x) == x && Double(shadow.y) == y, "\(name) offset")
        precondition(Double(shadow.radius) * 2 == blur, "\(name) radius \(shadow.radius) vs blur \(blur)")
    }

    /// Every control size, both platforms' values where a size has two.
    /// This test runs on the Mac, so the platform picks show the Mac value.
    private static func testControlSizesMatchTokensFile(_ tokens: [String: Any]) {
        let sizes = lengths(tokens, family: "size")
        for (name, value) in QuillControlSize.all {
            precondition(sizes[name] == Double(value), "\(name) is \(value) in Swift but \(sizes[name].map(String.init(describing:)) ?? "missing") in tokens.json")
        }
        let names = QuillControlSize.all.map(\.name)
        precondition(Set(names).count == names.count, "a control size is listed twice")
        // A size with an iPhone value carries both in Swift, in the same
        // enum (a control size, or a note layout size such as the list column).
        let layoutNames = QuillLayoutSize.all.map(\.name)
        for name in sizes.keys where name.hasSuffix("-iphone") {
            let base = String(name.dropLast("-iphone".count))
            precondition((names.contains(name) && names.contains(base)) || (layoutNames.contains(name) && layoutNames.contains(base)),
                         "tokens.json size \(name) needs \(base) and \(name) in QuillControlSize or QuillLayoutSize")
        }
        precondition(QuillControlSize.noteToolbarButton == QuillControlSize.noteToolbarButtonMac, "this Mac test sees the Mac value")
        precondition(QuillControlSize.checkbox == QuillControlSize.checkboxMac, "this Mac test sees the Mac checkbox")
        precondition(QuillControlSize.recordButton == QuillControlSize.recordButtonMac, "this Mac test sees the Mac record button")
        precondition(QuillControlSize.close == QuillControlSize.closeMac, "this Mac test sees the Mac close button")
        precondition(QuillControlSize.searchField == QuillControlSize.searchFieldMac, "this Mac test sees the Mac search field")
        // The iPhone's close button and search field are the touch minimum.
        precondition(QuillControlSize.closeIPhone == QuillControlSize.touchMin, "the iPhone close button is size-touch-min")
        precondition(QuillControlSize.searchFieldIPhone == QuillControlSize.touchMin, "the iPhone search field is size-touch-min")
        // The search field lines up with the sidebar's other header controls.
        precondition(sizes["size-toolbar-control"] == Double(QuillControlSize.searchFieldMac), "the search field is as tall as size-toolbar-control")
        // The iPhone's toolbar button is the minimum touch target.
        precondition(QuillControlSize.noteToolbarButtonIPhone == QuillControlSize.touchMin, "the iPhone toolbar button is size-touch-min")
        // The empty and issue discs are this module's: one only in
        // tokens.json fails too (#736 step 4).
        for name in sizes.keys where name.hasSuffix("-disc") {
            precondition(names.contains(name), "tokens.json size \(name) is missing from QuillControlSize")
        }
    }

    private static func testBreakpointsMatchTokensFile(_ tokens: [String: Any]) {
        let swift = Dictionary(uniqueKeysWithValues: QuillBreakpoint.scale.map { ($0.name, Double($0.value)) })
        assertSame(swift, lengths(tokens, family: "breakpoint"), "QuillBreakpoint")
        let values = QuillBreakpoint.scale.map(\.value)
        precondition(values == values.sorted() && Set(values).count == values.count, "breakpoints rise")
    }

    private static func testOpacitiesMatchTokensFile(_ tokens: [String: Any]) {
        let entries = (tokens["opacity"] as? [String: Any])?["tokens"] as? [[String: Any]] ?? []
        for (name, value) in QuillOpacity.all {
            guard let raw = entries.first(where: { $0["name"] as? String == name })?["value"] as? String,
                  let file = Double(raw) else {
                preconditionFailure("tokens.json has no opacity value for \(name)")
            }
            precondition(abs(value - file) < 0.0001, "\(name) is \(value) in Swift but \(raw) in tokens.json")
        }
        let swiftNames = Set(QuillOpacity.all.map(\.name))
        for name in entries.compactMap({ $0["name"] as? String }) where name.hasPrefix("opacity-status-") || name.hasPrefix("opacity-issue-") {
            precondition(swiftNames.contains(name), "tokens.json opacity \(name) is missing from QuillOpacity")
        }
        // The settings card's opacity is the alpha of the surface-card color.
        let colors = (tokens["color"] as? [String: Any])?["tokens"] as? [[String: Any]] ?? []
        guard let card = colors.first(where: { $0["name"] as? String == "surface-card" })?["value"] as? [String: String],
              card.count == 2 else {
            preconditionFailure("tokens.json has no light and dark surface-card")
        }
        for (theme, value) in card {
            guard let alpha = rgba(value)?.alpha else { preconditionFailure("surface-card (\(theme)) is \(value)") }
            precondition(abs(alpha - QuillOpacity.surfaceCard) < 0.0001, "surface-card (\(theme)) alpha \(alpha) vs opacity-surface-card \(QuillOpacity.surfaceCard)")
        }
    }

    /// Size, line height, weight, letter spacing and typeface of each style,
    /// by name, across every type group. A style in the `mono` family group
    /// is SF Mono in Swift; a style without `letterSpacing` has no tracking.
    private static func testTypeStylesMatchTokensFile(_ tokens: [String: Any]) {
        let groups = (tokens["type"] as? [String: Any])?["groups"] as? [[String: Any]] ?? []
        let styles = groups.flatMap { group in
            (group["styles"] as? [[String: Any]] ?? []).map { (style: $0, family: group["family"] as? String) }
        }
        func points(_ value: Any?) -> Double? {
            guard let raw = value as? String, raw.hasSuffix("px") else { return nil }
            return Double(raw.dropLast(2))
        }
        let swiftNamesList = QuillTypeStyle.all.map(\.name)
        precondition(Set(swiftNamesList).count == swiftNamesList.count, "a type style is listed twice")
        for (name, style) in QuillTypeStyle.all {
            guard let found = styles.first(where: { $0.style["name"] as? String == name }),
                  let size = points(found.style["fontSize"]), let lineHeight = points(found.style["lineHeight"]),
                  let weight = found.style["fontWeight"] as? Int else {
                preconditionFailure("tokens.json has no px fontSize, lineHeight and fontWeight for \(name)")
            }
            let entry = found.style
            precondition(Double(style.size) == size, "\(name) size \(style.size) vs tokens.json \(size)")
            precondition(Double(style.lineHeight) == lineHeight, "\(name) line height \(style.lineHeight) vs tokens.json \(lineHeight)")
            precondition(style.weight == weight, "\(name) weight \(style.weight) vs tokens.json \(weight)")
            func spacing(_ key: String, default fallback: Double) -> Double {
                guard entry[key] != nil else { return fallback }
                guard let value = points(entry[key]) else { preconditionFailure("\(name) \(key) is not px") }
                return value
            }
            let tracking = spacing("letterSpacing", default: 0)
            let trackingIPhone = spacing("letterSpacingIphone", default: tracking)
            precondition(Double(style.tracking) == tracking, "\(name) tracking \(style.tracking) vs tokens.json \(tracking)")
            precondition(Double(style.trackingIPhone) == trackingIPhone, "\(name) iPhone tracking \(style.trackingIPhone) vs tokens.json \(trackingIPhone)")
            let lineSpacing = spacing("lineSpacing", default: 0)
            let lineSpacingIPhone = spacing("lineSpacingIphone", default: lineSpacing)
            let paragraphSpacing = spacing("paragraphSpacing", default: 0)
            precondition(entry["paragraphSpacingIphone"] == nil, "\(name): paragraph spacing is the same on both apps (#736 Q6)")
            precondition(Double(style.lineSpacing) == lineSpacing, "\(name) line spacing \(style.lineSpacing) vs tokens.json \(lineSpacing)")
            precondition(Double(style.lineSpacingIPhone) == lineSpacingIPhone, "\(name) iPhone line spacing \(style.lineSpacingIPhone) vs tokens.json \(lineSpacingIPhone)")
            precondition(Double(style.paragraphSpacing) == paragraphSpacing, "\(name) paragraph spacing \(style.paragraphSpacing) vs tokens.json \(paragraphSpacing)")
            let isMono = (entry["family"] as? String ?? found.family) == "mono"
            precondition((style.design == .monospaced) == isMono, "\(name) is \(style.design) in Swift but family \(found.family ?? "-") in tokens.json")
        }
        precondition(QuillTypeStyle.metaMono.platformTracking == QuillTypeStyle.metaMono.tracking, "this Mac test sees the Mac tracking")
        precondition(QuillTypeStyle.noteTitle.fontWeight == .bold, "the note title is bold, as the Mac draws it")
        precondition(QuillTypeStyle.noteTitle.nsFont == NSFont.systemFont(ofSize: 28, weight: .bold), "the Mac title view's font")
        precondition(QuillTypeStyle.transcript.nsFont == NSFont.systemFont(ofSize: 15), "the Mac transcript editor's font")
        precondition(QuillTypeStyle.metaMono.nsFont == NSFont.monospacedSystemFont(ofSize: 10, weight: .regular), "a mono style is SF Mono in AppKit too")
        precondition(QuillTypeStyle.statusPercent.nsFont == NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular), "fixed-width digits in AppKit too")
        precondition(QuillTypeStyle.transcript.platformLineSpacing == 5 && QuillTypeStyle.transcript.platformParagraphSpacing == 6, "the Mac transcript keeps line spacing 5 and paragraph spacing 6")
        precondition(QuillTypeStyle.metaMono.scalesFromMacSize && QuillTypeStyle.metaChipMono.scalesFromMacSize, "the meta line keeps its Mac size on iOS and scales it")
        // Typing Korean into an empty transcript line must not change the
        // line's height (a fallback font draws Korean with a shorter line).
        let transcriptFont = QuillTypeStyle.transcript.nsFont
        let transcriptStyle = QuillTypeStyle.transcript.textViewParagraphStyle(
            lineHeight: NSLayoutManager().defaultLineHeight(for: transcriptFont)
        )
        func lineHeights(_ text: String) -> [CGFloat] {
            let storage = NSTextStorage(string: text, attributes: [.font: transcriptFont, .paragraphStyle: transcriptStyle])
            let layout = NSLayoutManager()
            let container = NSTextContainer(size: NSSize(width: 400, height: 1_000))
            layout.addTextContainer(container)
            storage.addLayoutManager(layout)
            storage.fixAttributes(in: NSRange(location: 0, length: storage.length))
            layout.ensureLayout(for: container)
            var heights: [CGFloat] = []
            layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { rect, _, _, _, _ in
                heights.append(rect.height)
            }
            // The last line has no line spacing after it, so its height
            // still follows its own font.
            return Array(heights.dropLast())
        }
        precondition(lineHeights("가나다\n\n라마바") == lineHeights("가나다\nㅛ\n라마바"), "typing Korean into an empty line keeps its height")
        precondition(lineHeights("abc\ndef\nghi") == lineHeights("가나\n다라\n마바"), "Korean and Latin lines are the same height")
        precondition(transcriptStyle.lineSpacing == 5 && transcriptStyle.paragraphSpacing == 6, "the paragraph style keeps the Mac spacing")
        // A banner's detail sits beside its title at the same size on both
        // platforms, so on iOS the two scale from the same text style (#744).
        precondition(QuillTypeStyle.callout.dynamicStyle == QuillTypeStyle.bannerTitle.dynamicStyle, "a banner's detail scales with its title on iOS")
        // An empty state's detail is the Mac's callout; only its iOS text
        // style differs (#736 step 4).
        let detail = QuillTypeStyle.emptyDetail, callout = QuillTypeStyle.callout
        precondition(detail.size == callout.size && detail.lineHeight == callout.lineHeight && detail.weight == callout.weight
            && detail.tracking == callout.tracking && detail.trackingIPhone == callout.trackingIPhone
            && detail.design == callout.design && detail.scalesFromMacSize == callout.scalesFromMacSize, "empty-detail draws like callout on the Mac")
        precondition(QuillTypeStyle.emptyDetail.dynamicStyle == .subheadline, "empty-detail follows .subheadline on iOS")
        // A settings row's second line on iOS is a list footer's size
        // (.footnote), not the smaller system caption (consent option A).
        precondition(QuillTypeStyle.caption.dynamicStyle == .footnote && QuillTypeStyle.body.dynamicStyle == .body,
                     "settings body follows .body and caption follows .footnote on iOS")
        let heading = QuillTypeStyle.summarySectionTitle, emptyTitle = QuillTypeStyle.emptyTitle
        precondition(heading.size == emptyTitle.size && heading.lineHeight == emptyTitle.lineHeight && heading.weight == emptyTitle.weight,
                     "summary-section-title keeps empty-title's Mac metrics (the Mac's .title3 Semibold, 15)")
        precondition(heading.dynamicStyle == .title3, "summary-section-title follows .title3 on iOS (#736 Q1)")
        precondition(NSFont.preferredFont(forTextStyle: .title3).pointSize == heading.size,
                     "macOS .title3 is \(NSFont.preferredFont(forTextStyle: .title3).pointSize) pt; summary-section-title draws \(heading.size)")
        for (name, style) in QuillTypeStyle.all {
            precondition(style.fontWeight != nil, "\(name) weight \(style.weight) is not a CSS weight")
        }
        precondition(QuillTypeStyle.statusTitle.fontWeight == .semibold, "600 is semibold")
        precondition(QuillTypeStyle.statusPercent.fontWeight == .regular, "400 is regular")
        precondition(QuillTypeStyle(size: 1, lineHeight: 1, weight: 350, dynamicStyle: .footnote).fontWeight == nil)
        precondition(QuillTypeStyle.statusPercent.monospacedDigits, "a percentage keeps its width as it changes")
        // The work-status styles are this module's: one only in tokens.json
        // fails too.
        let swiftNames = Set(QuillTypeStyle.all.map(\.name))
        for name in styles.compactMap({ $0.style["name"] as? String }) where name.hasPrefix("status-") || name.hasPrefix("empty-") || name.hasPrefix("summary-") {
            precondition(swiftNames.contains(name), "tokens.json style \(name) is missing from QuillTypeStyle")
        }
    }

    /// The note layout sizes (#697). The margins are steps of the spacing
    /// scale, so a margin can't drift off it.
    private static func testLayoutSizesMatchTokensFile(_ tokens: [String: Any]) {
        let sizes = lengths(tokens, family: "size")
        for (name, value) in QuillLayoutSize.all {
            precondition(sizes[name] == Double(value), "\(name) is \(value) in Swift but \(sizes[name].map(String.init(describing:)) ?? "missing") in tokens.json")
        }
        let layoutPrefixes = ["size-sidebar-notes", "size-sidebar-settings", "size-note-margin-", "size-note-body-"]
        for name in sizes.keys where layoutPrefixes.contains(where: name.hasPrefix) {
            precondition(QuillLayoutSize.all.contains { $0.name == name }, "tokens.json size \(name) is missing from QuillLayoutSize")
        }
        precondition(QuillLayoutSize.noteMarginCompact == QuillSpacing.space16, "compact margin is space-16")
        precondition(QuillLayoutSize.noteMarginRegular == QuillSpacing.space24, "regular margin is space-24")
        // Where the list first fits beside the note, it leaves the Mac's
        // narrowest note column, 520 pt.
        precondition(QuillBreakpoint.wide - QuillLayoutSize.sidebarNotesMac == 520, "800 = 280 list + 520 note")
        precondition(QuillLayoutSize.sidebarNotes == QuillLayoutSize.sidebarNotesMac, "this Mac test sees the Mac list column")
        precondition(QuillLayoutSize.sidebarSettings == QuillLayoutSize.sidebarSettingsMac, "this Mac test sees the Mac settings sidebar")
        // The iPad's wider list (quill-universal-private#306) still leaves a note column at the
        // narrowest wide window: 800 − 320 = 480, about an iPhone's width.
        precondition(QuillBreakpoint.wide - QuillLayoutSize.sidebarNotesIPhone == 480, "800 = 320 list + 480 note on the iPad")
    }

    /// Rounds half away from zero, as the hex values in tokens.json were
    /// written (issue-warning's green, 0.70 × 255 = 178.5, is #b3).
    private static func hexString(_ rgb: QuillColor.RGB) -> String {
        let channels = [rgb.red, rgb.green, rgb.blue].map { Int(($0 * 255).rounded()) }
        return "#" + channels.map { String(format: "%02x", $0) }.joined()
    }

    /// #624: interactive tint follows the system accent color (`accent` in
    /// tokens.json), so no view writes blue by hand.
    private static func testNoHardCodedBlueInAppViews() {
        let fileManager = FileManager.default
        let roots = ["Sources"] + ((try? fileManager.contentsOfDirectory(atPath: "Packages")) ?? [])
            .map { "Packages/\($0)/Sources" }
        let patterns = ["Color.blue", ".foregroundStyle(.blue", "? .blue :", ".tint(.blue"]
        var offenders: [String] = []
        for root in roots {
            guard let files = fileManager.enumerator(atPath: root) else { continue }
            for case let file as String in files where file.hasSuffix(".swift") {
                let path = "\(root)/\(file)"
                guard let source = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
                for pattern in patterns where source.contains(pattern) {
                    offenders.append("\(path): \(pattern)")
                }
            }
        }
        precondition(offenders.isEmpty, "Use Color.accentColor, not blue: \(offenders)")
    }


    /// #625: every single-choice list row draws through OptionRowLabel, so
    /// selected rows look the same in every Settings tab.
    private static func testSingleChoiceRowsUseOptionRow() {
        let rows: [(file: String, type: String)] = [
            ("Sources/SettingsView.swift", "struct OverlayLayoutOptionRow: View {"),
            ("Sources/SettingsView.swift", "struct OverlayWaveformModeOptionRow: View {"),
            ("Sources/SettingsView.swift", "struct MicrophoneOptionRow: View {"),
            ("Sources/ShortcutComponents.swift", "private struct ShortcutPresetRow: View {"),
            ("Sources/ShortcutComponents.swift", "private struct ShortcutCaptureRow: View {"),
        ]
        for row in rows {
            guard let source = try? String(contentsOfFile: row.file, encoding: .utf8),
                  let start = source.range(of: row.type) else {
                preconditionFailure("\(row.type) not found in \(row.file)")
            }
            let rest = source[start.upperBound...]
            let end = rest.range(of: "\nstruct ")?.lowerBound
                ?? rest.range(of: "\nprivate struct ")?.lowerBound
                ?? rest.endIndex
            let body = rest[..<end]
            precondition(body.contains("OptionRowLabel("), "\(row.type) should draw with OptionRowLabel")
            precondition(body.contains(".optionRowAccessibility(isSelected: isSelected)"), "\(row.type) should read its state to VoiceOver")
            precondition(!body.contains("\"checkmark.circle.fill\""), "\(row.type) draws its own check")
        }
    }

    /// #627: spacing 7 and 18 and radius 14 left the scale; views use the
    /// nearest step. Intentional exceptions are listed in the README.
    private static func testNoRetiredOffScaleValuesInViews() {
        let fileManager = FileManager.default
        let roots = ["Sources"] + ((try? fileManager.contentsOfDirectory(atPath: "Packages")) ?? [])
            .map { "Packages/\($0)/Sources" }
        var patterns: [String] = []
        for value in [7, 18] {
            patterns += [
                "spacing: \(value))", "spacing: \(value),",
                ".padding(\(value))", ".padding(.horizontal, \(value))",
                ".padding(.vertical, \(value))", ".padding(.top, \(value))",
                ".padding(.bottom, \(value))", ".padding(.leading, \(value))",
                ".padding(.trailing, \(value))",
            ]
        }
        patterns += ["cornerRadius: 14)", "cornerRadius: 14,", "cornerRadius(14)"]
        var offenders: [String] = []
        for root in roots {
            guard let files = fileManager.enumerator(atPath: root) else { continue }
            for case let file as String in files where file.hasSuffix(".swift") {
                let path = "\(root)/\(file)"
                guard let source = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
                for pattern in patterns where source.contains(pattern) {
                    offenders.append("\(path): \(pattern)")
                }
            }
        }
        precondition(offenders.isEmpty, "Off-scale value; use the nearest QuillSpacing/QuillRadius step: \(offenders)")
    }

    /// #629: the sidebar already names the page, and the window hides its
    /// title, so Settings pages start with their first card, not a large
    /// title.
    private static func testSettingsPagesHaveNoPageTitle() {
        for file in [
            "Sources/SettingsView.swift",
            "Sources/SyncSettingsView.swift",
            "Sources/AIToolsSettingsView.swift",
            "Sources/HistoryRecoveryView.swift",
        ] {
            guard let source = try? String(contentsOfFile: file, encoding: .utf8) else {
                preconditionFailure("\(file) not found")
            }
            precondition(!source.contains(".font(.largeTitle"), "\(file) shows a large page title")
        }
        guard let recovery = try? String(contentsOfFile: "Sources/HistoryRecoveryView.swift", encoding: .utf8) else {
            preconditionFailure("HistoryRecoveryView.swift not found")
        }
        precondition(!recovery.contains("Text(\"Recently Deleted\")\n                    .font(.title2"), "Recently Deleted shows a page title")
    }


    /// #736 step 10: every named curve matches tokens.json, written as
    /// "<kind> <numbers…>" (a spring: response, damping, blend; a timing
    /// curve: x1 y1 x2 y2 duration).
    private static func testMotionMatchesTokensFile(_ tokens: [String: Any]) {
        let entries = (tokens["motion"] as? [String: Any])?["tokens"] as? [[String: Any]] ?? []
        func expected(_ curve: QuillCurve) -> String {
            func n(_ value: Double) -> String {
                value == value.rounded() ? String(Int(value)) : String(value)
            }
            switch curve.kind {
            case .easeInOut: return "easeInOut \(n(curve.duration))"
            case .easeOut: return "easeOut \(n(curve.duration))"
            case .easeIn: return "easeIn \(n(curve.duration))"
            case .linear: return "linear \(n(curve.duration))"
            case let .spring(damping, blend): return "spring \(n(curve.duration)) \(n(damping)) \(n(blend))"
            case let .timingCurve(x1, y1, x2, y2): return "timingCurve \(n(x1)) \(n(y1)) \(n(x2)) \(n(y2)) \(n(curve.duration))"
            }
        }
        for (name, curve) in QuillCurve.all {
            guard let value = entries.first(where: { $0["name"] as? String == name })?["value"] as? String else {
                preconditionFailure("tokens.json has no motion value for \(name)")
            }
            precondition(value == expected(curve), "\(name) is \(expected(curve)) in Swift but \(value) in tokens.json")
        }
        guard let bar = entries.first(where: { $0["name"] as? String == "motion-waveform-bar" })?["value"] as? String else {
            preconditionFailure("tokens.json has no motion-waveform-bar")
        }
        precondition(bar == "spring * \(QuillCurve.waveformBarDamping) 0", "motion-waveform-bar damping differs: \(bar)")
        let names = Set(QuillCurve.all.map(\.name) + ["motion-waveform-bar"])
        for name in entries.compactMap({ $0["name"] as? String }) {
            precondition(names.contains(name), "tokens.json motion \(name) is missing from QuillCurve")
        }
    }

    /// #395: no text under 10 pt. Smaller sizes are symbols only.
    private static func testNoTextUnderTenPoints() {
        for style in [QuillTypeStyle.metaLabel, .badgeLabel, .metaMono, .metaChipMono, .caption] {
            precondition(style.size >= 10, "\(style.size) pt is too small to read")
        }
        let small = try! NSRegularExpression(pattern: #"\.font\(\.system\(size: [0-9](\.[0-9]+)?[,)]"#)
        for root in ["Sources", "Packages/QuillNoteUI/Sources"] {
            guard let files = FileManager.default.enumerator(atPath: root) else { preconditionFailure("no \(root)") }
            for case let file as String in files where file.hasSuffix(".swift") {
                let lines = ((try? String(contentsOfFile: "\(root)/\(file)", encoding: .utf8)) ?? "").components(separatedBy: "\n")
                for (index, line) in lines.enumerated()
                where small.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                    let drawn = lines[max(0, index - 4)..<index].last {
                        let text = $0.trimmingCharacters(in: .whitespaces)
                        return text.hasPrefix("Image(") || text.hasPrefix("Text(") || text.hasPrefix("Label(")
                    } ?? ""
                    precondition(drawn.contains("Image("), "\(file):\(index + 1) draws text under 10 pt")
                }
            }
        }
    }

    /// #736 step 10: views take their curves from QuillCurve, so a new
    /// transition gets a name instead of a literal.
    private static func testNoAnimationLiteralsInViews() {
        let fileManager = FileManager.default
        let roots = ["Sources"] + ((try? fileManager.contentsOfDirectory(atPath: "Packages")) ?? [])
            .map { "Packages/\($0)/Sources" }
        let patterns = [".easeInOut(duration:", ".easeOut(duration:", ".easeIn(duration:", ".linear(duration:", ".spring(response:", ".timingCurve("]
        var offenders: [String] = []
        for root in roots {
            guard let files = fileManager.enumerator(atPath: root) else { continue }
            for case let file as String in files where file.hasSuffix(".swift") && !file.hasSuffix("QuillDesignTokens.swift") {
                let path = "\(root)/\(file)"
                guard let source = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
                for pattern in patterns where source.contains(pattern) {
                    offenders.append("\(path): \(pattern)")
                }
            }
        }
        precondition(offenders.isEmpty, "Name the curve in QuillCurve instead: \(offenders)")
    }

}
