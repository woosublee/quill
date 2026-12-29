import SwiftUI
import QuillDesignTokens

// The one-line notice above a note's content, the same on the Mac and the
// iPhone (#744). It is drawn only from the design tokens; each app passes
// its own localized strings and the tint. The platforms differ only where
// they must: the iPhone has no tooltips, so a detail that doesn't fit goes
// behind the info button, and its buttons get a 44 pt touch area.

/// The text the banner's own controls show. Each app passes its own
/// localized strings.
public struct NoteBannerStrings: Sendable {
    public var showLess: String
    public var showAllNotices: String
    public var dismiss: String
    /// The spoken name of the info button that holds a detail too long to
    /// sit beside the title (the iPhone only).
    public var details: String

    public init(showLess: String, showAllNotices: String, dismiss: String, details: String) {
        self.showLess = showLess
        self.showAllNotices = showAllNotices
        self.dismiss = dismiss
        self.details = details
    }
}

/// Lets the first banner of a group reveal or hide the rest.
public struct NoteBannerExpansion {
    public let hiddenCount: Int
    public let isExpanded: Bool
    public let toggle: () -> Void

    public init(hiddenCount: Int, isExpanded: Bool, toggle: @escaping () -> Void) {
        self.hiddenCount = hiddenCount
        self.isExpanded = isExpanded
        self.toggle = toggle
    }
}

/// A button beside the banner's text (the iPhone's "Show Summary", for
/// example).
public struct NoteBannerAction {
    public let title: String
    /// Drawn filled with the accent color, like the Mac's default button
    /// (the comparison bar's "Keep Current"). Plain by default.
    public let isProminent: Bool
    public let perform: () -> Void

    public init(title: String, isProminent: Bool = false, perform: @escaping () -> Void) {
        self.title = title
        self.isProminent = isProminent
        self.perform = perform
    }
}

/// What the banner's info button shows: lines of text (the issue's body
/// and suggestion), then label and value rows (the diagnostic details),
/// like the Mac issue banner's popover.
public struct NoteBannerDetails {
    public struct Row: Hashable {
        public let label: String
        public let value: String

        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    /// The info button's spoken name ("Issue Details").
    public let label: String
    public let lines: [String]
    public let rows: [Row]

    public init(label: String, lines: [String], rows: [Row] = []) {
        self.label = label
        self.lines = lines.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        self.rows = rows.filter {
            !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    public var isEmpty: Bool { lines.isEmpty && rows.isEmpty }

    /// These details with `leading` lines first: what the banner row can't
    /// show (the whole title when it is cut short, then a detail that
    /// doesn't fit beside it). Each line appears once, in that order, and
    /// the details' own lines follow without the ones already shown.
    public func withLeadingLines(_ leading: [String]) -> NoteBannerDetails {
        var shown: [String] = []
        for line in leading + lines where !shown.contains(line) {
            shown.append(line)
        }
        return NoteBannerDetails(label: label, lines: shown, rows: rows)
    }

    /// The details a banner shows behind its info button: nil when there is
    /// nothing to show, so no button appears.
    public static func shown(_ details: NoteBannerDetails?) -> NoteBannerDetails? {
        guard let details, !details.isEmpty else { return nil }
        return details
    }
}

public struct NoteBanner: View {
    let systemImage: String
    let tint: Color
    let title: String
    let detail: String
    let strings: NoteBannerStrings
    var action: NoteBannerAction?
    var expansion: NoteBannerExpansion?
    var onDismiss: (() -> Void)?
    var details: NoteBannerDetails?

    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Whether the info popover is open. It belongs to the banner, not to
    /// one of the rows `ViewThatFits` picks from, so an open popover stays
    /// open when a small width change picks another row (quill#898).
    @State private var isShowingDetails = false
    /// The popover's action waiting for the popover to close. It belongs
    /// to the banner too, so a row change while the popover closes doesn't
    /// drop it.
    @State private var pendingDetailsAction: (() -> Void)?
    #endif

    public init(
        systemImage: String,
        tint: Color,
        title: String,
        detail: String,
        strings: NoteBannerStrings,
        action: NoteBannerAction? = nil,
        expansion: NoteBannerExpansion? = nil,
        onDismiss: (() -> Void)? = nil,
        details: NoteBannerDetails? = nil
    ) {
        self.systemImage = systemImage
        self.tint = tint
        self.title = title
        self.detail = detail
        self.strings = strings
        self.action = action
        self.expansion = expansion
        self.onDismiss = onDismiss
        self.details = NoteBannerDetails.shown(details)
    }

    #if os(iOS)
    /// A banner whose info popover starts open, for tests (quill#898):
    /// a unit test can't press the info button.
    init(
        systemImage: String,
        tint: Color,
        title: String,
        detail: String,
        strings: NoteBannerStrings,
        action: NoteBannerAction? = nil,
        expansion: NoteBannerExpansion? = nil,
        onDismiss: (() -> Void)? = nil,
        details: NoteBannerDetails? = nil,
        showsDetailsAtFirst: Bool
    ) {
        self.init(
            systemImage: systemImage,
            tint: tint,
            title: title,
            detail: detail,
            strings: strings,
            action: action,
            expansion: expansion,
            onDismiss: onDismiss,
            details: details
        )
        _isShowingDetails = State(initialValue: showsDetailsAtFirst)
    }
    #endif

    public var body: some View {
        #if os(macOS)
        macBody
        #else
        touchBody
        #endif
    }

    private var spokenText: String {
        detail.isEmpty ? title : "\(title) \(detail)"
    }

    private var icon: some View {
        Image(systemName: systemImage)
            #if os(macOS)
            // 11 pt has no token yet (#736); it stays a literal for now.
            .font(.system(size: 11, weight: .semibold))
            #else
            .quillTextStyle(.bannerTitle)
            #endif
            .foregroundStyle(tint)
            .accessibilityHidden(true)
    }

    private var detailText: some View {
        Text(detail)
            .quillTextStyle(.callout)
            .foregroundStyle(.secondary)
    }

    // MARK: Mac

    #if os(macOS)
    /// The detail shows beside the title when it fits, and as a tooltip
    /// always.
    private var macBody: some View {
        HStack(spacing: QuillSpacing.space8) {
            icon
            if let expansion {
                titleText
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: spokenText))
                Spacer(minLength: 0)
                NoteBannerExpansionButton(expansion: expansion, strings: strings)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: QuillSpacing.space8) {
                        titleText
                        detailText
                            .lineLimit(1)
                            .fixedSize()
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 0) {
                        titleText
                        Spacer(minLength: 0)
                    }
                }
                // Title and detail read as one element; the close button
                // stays a separate control.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: spokenText))
            }
            if let details {
                NoteBannerDetailsButton(details: details)
            }
            if let action {
                NoteBannerActionButton(action: action)
            }
            if let onDismiss {
                NoteBannerDismissButton(label: strings.dismiss, action: onDismiss)
            }
        }
        .padding(.leading, QuillSpacing.space10)
        .padding(.trailing, hasSmallControl ? QuillSpacing.space6 : QuillSpacing.space10)
        .padding(.vertical, hasSmallControl ? QuillSpacing.space6 : QuillSpacing.space7)
        .noteBannerBackground()
        // The title can be cut off in a narrow column; a banner without a
        // detail shows the whole title instead.
        .help(Text(verbatim: detail.isEmpty ? title : detail))
    }

    /// A 20 pt control (close or info) sets the banner's height, like the
    /// close button always has.
    private var hasSmallControl: Bool { onDismiss != nil || details != nil }

    private var titleText: some View {
        Text(title)
            .quillTextStyle(.bannerTitle)
            .lineLimit(1)
            .truncationMode(.tail)
    }
    #endif

    // MARK: iPhone and iPad

    #if os(iOS)
    /// The same rule as the Mac and the design system's StatusBanner: one
    /// line. The detail shows beside the title when both fit; otherwise it
    /// moves behind the info button, first in its popover, since the phone
    /// has no tooltip. A title too long for the line ends in "…" like the
    /// Mac's, and the popover then starts with the whole title (#872). A
    /// group's first banner shows only its title while folded, like the
    /// Mac. Buttons have a 44 pt touch area, so a banner with one is 44 pt
    /// tall. When even a shortened title leaves no room for the action
    /// beside the buttons (a narrow iPhone or iPad column, quill#878), the
    /// action moves into the info button's popover, below the details, so
    /// the close button stays on screen. At accessibility text sizes
    /// nothing is cut off: the title wraps and the action drops to its own
    /// line so it doesn't squeeze the title.
    private var touchBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            // ViewThatFits measures each title at its one-line width, so a
            // title that doesn't fit moves on to the next layout; the last
            // one is used when none fits. A shortened title beside an
            // action counts as its narrowest (`shortenedTitleMinWidth`), so
            // the action moves into the popover only when even that
            // doesn't fit (quill#878).
            ViewThatFits(in: .horizontal) {
                if showsDetail {
                    touchRow(.detailBeside)
                }
                touchRow(.titleOnly)
                touchRow(.titleShortened)
                if movesActionIntoDetails {
                    touchRow(.actionInDetails)
                }
            }
            if let action, stacksAction {
                NoteBannerActionButton(action: action)
            }
        }
        // The popover hangs from one view that stays put while the rows
        // change, placed over whichever info button is on screen, with
        // that row's contents (quill#898).
        .overlayPreferenceValue(NoteBannerDetailsAnchorKey.self) { anchor in
            if let anchor {
                GeometryReader { proxy in
                    let rect = proxy[anchor.bounds]
                    // Only the placeholder ignores touches and VoiceOver,
                    // not the popover it presents.
                    Color.clear
                        .frame(width: rect.width, height: rect.height)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .modifier(NoteBannerDetailsPopover(
                            isShowing: $isShowingDetails,
                            pendingAction: $pendingDetailsAction,
                            details: anchor.details,
                            action: anchor.action
                        ))
                        .position(x: rect.midX, y: rect.midY)
                }
                // A row without the info button closes the popover, so it
                // doesn't open by itself when the button comes back, and
                // runs an action pressed just before, once.
                .onDisappear {
                    isShowingDetails = false
                    let perform = pendingDetailsAction
                    pendingDetailsAction = nil
                    perform?()
                }
            }
        }
        .padding(.leading, QuillSpacing.space10)
        .padding(.trailing, onDismiss == nil && expansion == nil ? QuillSpacing.space10 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .noteBannerBackground()
    }

    private enum TouchLayout {
        /// Title and detail side by side.
        case detailBeside
        /// The whole title; the detail, if any, behind the info button.
        case titleOnly
        /// The title cut short with "…" (or wrapped, at accessibility
        /// sizes); the info button holds the whole title and the detail.
        case titleShortened
        /// The title cut short with "…" and the action in the info
        /// button's popover: the row has no room for the action beside
        /// a shortened title (quill#878).
        case actionInDetails
    }

    /// The narrowest a shortened title gets before the action moves into
    /// the info button's popover: a word or two and "…", growing with the
    /// title's text size. 72 is off the spacing scale (#736); it stays a
    /// literal for now.
    @ScaledMetric(relativeTo: .caption) private var shortenedTitleMinWidth: CGFloat = 72

    /// The action can leave the row only when it sits on the row. A banner
    /// without close or "+N" moves it too: an action wider than the row
    /// would otherwise run off the edge.
    private var movesActionIntoDetails: Bool { action != nil && !stacksAction }

    /// A folded group's first banner shows only its title, like the Mac.
    private var showsDetail: Bool {
        !detail.isEmpty && expansion?.isExpanded != false
    }

    private func touchRow(_ layout: TouchLayout) -> some View {
        let rowDetails = detailsButtonContent(layout)
        return HStack(spacing: QuillSpacing.space8) {
            HStack(alignment: .firstTextBaseline, spacing: QuillSpacing.space8) {
                icon
                Group {
                    switch layout {
                    case .detailBeside:
                        HStack(spacing: QuillSpacing.space8) {
                            titleText.lineLimit(1).fixedSize()
                            detailText.lineLimit(1).fixedSize()
                        }
                    case .titleOnly:
                        titleText.lineLimit(1).fixedSize()
                    case .titleShortened:
                        // ViewThatFits measures a row at its ideal width, so
                        // the title counts as its narrowest here: the row
                        // fits when the action and buttons leave it that much.
                        titleText
                            .lineLimit(stacksAction ? nil : 1)
                            .truncationMode(.tail)
                            .frame(
                                idealWidth: movesActionIntoDetails ? shortenedTitleMinWidth : nil,
                                maxWidth: .infinity,
                                alignment: .leading
                            )
                    case .actionInDetails:
                        titleText
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .layoutPriority(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Title and detail read as one element when both are shown;
                // the buttons stay separate controls. VoiceOver reads the
                // whole title here; a detail behind the info button is read
                // there, with the rest of the popover, and not here too
                // (#869).
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: layout == .detailBeside ? spokenText : title))
            }
            // Without buttons, space-7 above and below like the Mac. With
            // one, its 44 pt touch area sets the height, and the text keeps
            // 3 pt above and below.
            .padding(.vertical, hasRowButtons(details: rowDetails) ? QuillSpacing.space3 : QuillSpacing.space7)
            .layoutPriority(1)
            if let rowDetails {
                let detailsAction = layout == .actionInDetails ? action : nil
                // Several banners can each have one, so the spoken name says which, like the close button.
                NoteBannerDetailsTrigger(
                    details: rowDetails,
                    spokenLabel: "\(rowDetails.label), \(title)",
                    action: detailsAction,
                    isShowing: $isShowingDetails
                )
                .anchorPreference(key: NoteBannerDetailsAnchorKey.self, value: .bounds) {
                    NoteBannerDetailsAnchor(bounds: $0, details: rowDetails, action: detailsAction)
                }
            }
            if let action, !stacksAction, layout != .actionInDetails {
                NoteBannerActionButton(action: action)
            }
            if let expansion {
                NoteBannerExpansionButton(expansion: expansion, strings: strings)
            }
            if let onDismiss {
                NoteBannerDismissButton(label: "\(strings.dismiss), \(title)", action: onDismiss)
            }
        }
    }

    /// The info button's popover: what the row can't show (the whole title
    /// when it is cut short, then a detail that doesn't sit beside the
    /// title), then the banner's own details, each line once
    /// (`NoteBannerDetails.withLeadingLines`).
    private func detailsButtonContent(_ layout: TouchLayout) -> NoteBannerDetails? {
        var leading: [String] = []
        if layout == .titleShortened || layout == .actionInDetails, !stacksAction {
            leading.append(title)
        }
        if showsDetail, layout != .detailBeside {
            leading.append(detail)
        }
        guard !leading.isEmpty else { return details }
        return (details ?? NoteBannerDetails(label: strings.details, lines: []))
            .withLeadingLines(leading)
    }

    private var stacksAction: Bool { dynamicTypeSize.isAccessibilitySize }

    private func hasRowButtons(details: NoteBannerDetails?) -> Bool {
        // A row whose action is in the popover still has the info button.
        onDismiss != nil || expansion != nil || details != nil || (action != nil && !stacksAction)
    }

    private var titleText: some View {
        Text(title)
            .quillTextStyle(.bannerTitle)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
    }
    #endif
}

/// The "+N" / "Show Less" pill on the first banner of a group.
public struct NoteBannerExpansionButton: View {
    let expansion: NoteBannerExpansion
    let strings: NoteBannerStrings

    public init(expansion: NoteBannerExpansion, strings: NoteBannerStrings) {
        self.expansion = expansion
        self.strings = strings
    }

    public var body: some View {
        Button(action: expansion.toggle) {
            Group {
                if expansion.isExpanded {
                    Text(verbatim: strings.showLess)
                } else {
                    Text(verbatim: "+\(expansion.hiddenCount)")
                }
            }
            #if os(macOS)
            // 11 pt has no token yet (#736).
            .font(.system(size: 11, weight: .semibold))
            #else
            .quillTextStyle(.bannerTitle)
            .lineLimit(1)
            .fixedSize()
            #endif
            .foregroundStyle(.secondary)
            // The primary 8% fill has no token yet (#736).
            .padding(.horizontal, QuillSpacing.space8)
            .padding(.vertical, QuillSpacing.space2)
            .background(Capsule().fill(Color.primary.opacity(0.08)))
            #if os(macOS)
            .contentShape(Capsule())
            #else
            // The pill keeps the Mac size; the touch area is 44 pt.
            .frame(minWidth: QuillControlSize.touchMin, minHeight: QuillControlSize.touchMin)
            .contentShape(Rectangle())
            #endif
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .help(expansion.isExpanded ? strings.showLess : strings.showAllNotices)
        #endif
        .accessibilityLabel(expansion.isExpanded ? strings.showLess : strings.showAllNotices)
        #if os(iOS)
        // Folded, it also reads how many notices are hidden.
        .accessibilityValue(Text(verbatim: expansion.isExpanded ? "" : "+\(expansion.hiddenCount)"))
        #endif
    }
}

/// The close button every one-line banner shares.
public struct NoteBannerDismissButton: View {
    let label: String
    let action: () -> Void

    public init(label: String, action: @escaping () -> Void) {
        self.label = label
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                #if os(macOS)
                // 9 pt has no token yet (#736).
                .font(.system(size: 9, weight: .semibold))
                #else
                // Grows with Dynamic Type beside the title.
                .font(.system(.caption2, weight: .semibold))
                #endif
                .foregroundStyle(.secondary)
                #if os(macOS)
                .frame(width: 20, height: 20)
                .contentShape(Circle())
                #else
                // The glyph keeps the Mac size; the touch area is 44 pt.
                .frame(width: QuillControlSize.touchMin, height: QuillControlSize.touchMin)
                .contentShape(Rectangle())
                #endif
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// A small neutral button beside a banner's text: a primary 8% fill (no
/// token yet, #736) and a 1 pt `hairline` edge, on `radius-6`.
public struct NoteBannerActionButton: View {
    let action: NoteBannerAction
    /// In the info popover the label wraps to the popover's width instead
    /// of keeping one line (quill#878); on the row it keeps one line.
    var wrapsTitle = false

    public init(action: NoteBannerAction) {
        self.action = action
    }

    init(action: NoteBannerAction, wrapsTitle: Bool) {
        self.action = action
        self.wrapsTitle = wrapsTitle
    }

    public var body: some View {
        let button = Button(action: action.perform) {
            Text(verbatim: action.title)
                #if os(macOS)
                // 11.5 pt has no token yet (#736).
                .font(.system(size: 11.5, weight: .medium))
                #else
                .font(.system(.caption, weight: .medium))
                #endif
                .lineLimit(wrapsTitle ? nil : 1)
                .fixedSize(horizontal: !wrapsTitle, vertical: true)
                .modifier(NoteBannerProminentLabel(isProminent: action.isProminent))
                .padding(.horizontal, QuillSpacing.space9)
                .padding(.vertical, QuillSpacing.space3)
                .background(NoteBannerButtonSurface(isProminent: action.isProminent))
                .contentShape(RoundedRectangle(cornerRadius: QuillRadius.radius6))
                #if os(iOS)
                .frame(minHeight: QuillControlSize.touchMin)
                .contentShape(Rectangle())
                #endif
        }
        if action.isProminent {
            button.buttonStyle(NoteBannerProminentPressStyle()).fixedSize(horizontal: !wrapsTitle, vertical: true)
        } else {
            button.buttonStyle(.plain).fixedSize(horizontal: !wrapsTitle, vertical: true)
        }
    }
}

/// Pressed and disabled looks for the accent-filled action, like the
/// system's prominent button. A plain action keeps `.plain`.
private struct NoteBannerProminentPressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

/// White text on the accent fill. A plain button keeps the text color it
/// inherits, so existing banners draw exactly as before.
private struct NoteBannerProminentLabel: ViewModifier {
    let isProminent: Bool

    func body(content: Content) -> some View {
        if isProminent {
            content.foregroundStyle(Color.white)
        } else {
            content
        }
    }
}

/// The banner's info button and its popover: the lines, then the label
/// and value rows. It is the Mac issue banner's ⓘ (`QuillUserIssueView`
/// draws it too), shared so the iPhone shows the same details (#234). On
/// the iPhone the popover stays a popover instead of a sheet. A banner too
/// narrow for its action puts it here, below the details (quill#878);
/// pressing it closes the popover.
public struct NoteBannerDetailsButton: View {
    let details: NoteBannerDetails
    let spokenLabel: String
    var action: NoteBannerAction?
    @State private var isShowing = false
    @State private var pendingAction: (() -> Void)?

    public init(details: NoteBannerDetails, spokenLabel: String? = nil, action: NoteBannerAction? = nil) {
        self.details = details
        self.spokenLabel = spokenLabel ?? details.label
        self.action = action
    }

    public var body: some View {
        NoteBannerDetailsTrigger(details: details, spokenLabel: spokenLabel, action: action, isShowing: $isShowing)
            .modifier(NoteBannerDetailsPopover(
                isShowing: $isShowing,
                pendingAction: $pendingAction,
                details: details,
                action: action
            ))
    }
}

/// The info button alone. `NoteBannerDetailsButton` hangs the popover from
/// it; the iPhone banner hangs it from a view that outlives its rows
/// (quill#898).
struct NoteBannerDetailsTrigger: View {
    let details: NoteBannerDetails
    let spokenLabel: String
    let action: NoteBannerAction?
    @Binding var isShowing: Bool

    var body: some View {
        Button {
            isShowing.toggle()
        } label: {
            Image(systemName: "info.circle")
                #if os(macOS)
                // 11 pt has no token yet (#736); it stays a literal for now.
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: QuillControlSize.close, height: QuillControlSize.close)
                .contentShape(Circle())
                #else
                .quillTextStyle(.bannerTitle)
                .foregroundStyle(.secondary)
                .frame(minWidth: QuillControlSize.touchMin, minHeight: QuillControlSize.touchMin)
                .contentShape(Rectangle())
                #endif
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .help(Text(verbatim: details.label))
        #endif
        .accessibilityLabel(Text(verbatim: spokenLabel))
        // VoiceOver offers the moved action on the button itself, so it
        // isn't lost behind the popover (quill#878).
        .modifier(NoteBannerDetailsSpokenAction(action: action))
    }
}

/// The info popover: the lines, the label and value rows, then a moved
/// action, which runs once the popover has closed.
struct NoteBannerDetailsPopover: ViewModifier {
    @Binding var isShowing: Bool
    /// The popover's action, run once the popover has closed so a screen
    /// it opens isn't presented over a closing popover.
    @Binding var pendingAction: (() -> Void)?
    let details: NoteBannerDetails
    let action: NoteBannerAction?

    func body(content: Content) -> some View {
        content.popover(isPresented: $isShowing, arrowEdge: .bottom) {
            Group {
                #if os(iOS)
                if #available(iOS 16.4, *) {
                    popoverContent.presentationCompactAdaptation(.popover)
                } else {
                    popoverContent
                }
                #else
                popoverContent.clearsInitialFocus()
                #endif
            }
            .onDisappear {
                let perform = pendingAction
                pendingAction = nil
                perform?()
            }
        }
    }

    private var popoverContent: some View {
        VStack(alignment: .leading, spacing: QuillSpacing.space8) {
            ForEach(Array(details.lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line)
                    #if os(macOS)
                    // The Mac popover's sizes (12 and 11 pt) have no token yet (#736).
                    .font(.system(size: 12))
                    #else
                    .quillTextStyle(.callout)
                    #endif
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !details.rows.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: QuillSpacing.space12, verticalSpacing: QuillSpacing.space4) {
                    ForEach(Array(details.rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            Text(verbatim: row.label)
                                .foregroundStyle(.secondary)
                            Text(verbatim: row.value)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                #if os(macOS)
                .font(.system(size: 11))
                #else
                .quillTextStyle(.callout)
                #endif
            }
            if let action {
                NoteBannerActionButton(
                    action: NoteBannerAction(title: action.title, isProminent: action.isProminent) {
                        pendingAction = action.perform
                        isShowing = false
                    },
                    wrapsTitle: true
                )
            }
        }
        .padding(QuillSpacing.space12)
        .frame(width: 300, alignment: .leading)
        // The popover takes this height. Without it, one sized before a long
        // value wrapped cut the first and last lines (#1063).
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The info button's VoiceOver action for a banner action moved into its
/// popover.
private struct NoteBannerDetailsSpokenAction: ViewModifier {
    let action: NoteBannerAction?

    func body(content: Content) -> some View {
        if let action {
            content.accessibilityAction(named: Text(verbatim: action.title), action.perform)
        } else {
            content
        }
    }
}

/// A banner or issue row button's chrome.
public struct NoteBannerButtonSurface: View {
    var isProminent = false
    @Environment(\.colorScheme) private var colorScheme

    public init(isProminent: Bool = false) {
        self.isProminent = isProminent
    }

    public var body: some View {
        if isProminent {
            RoundedRectangle(cornerRadius: QuillRadius.radius6)
                .fill(Color.accentColor)
        } else {
            RoundedRectangle(cornerRadius: QuillRadius.radius6)
                .fill(Color.primary.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: QuillRadius.radius6)
                        .strokeBorder(QuillColor.hairline.color(for: colorScheme), lineWidth: 1)
                )
        }
    }
}

/// The surface behind every banner and inline issue row: `fill-banner`, a
/// 1 pt `hairline-strong` edge, and `shadow-banner`.
public struct NoteBannerSurface: View {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    public init(cornerRadius: CGFloat = QuillRadius.radius9) {
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(QuillColor.fillBanner.color(for: colorScheme))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(QuillColor.hairlineStrong.color(for: colorScheme), lineWidth: 1)
            )
            .quillShadow(.banner)
    }
}

extension View {
    /// The shared banner look on `radius-9`.
    public func noteBannerBackground() -> some View {
        background(NoteBannerSurface())
    }
}

/// Where the iPhone banner's info button is, and what its popover holds
/// for the row on screen (quill#898).
struct NoteBannerDetailsAnchor {
    let bounds: Anchor<CGRect>
    let details: NoteBannerDetails
    let action: NoteBannerAction?
}

struct NoteBannerDetailsAnchorKey: PreferenceKey {
    static var defaultValue: NoteBannerDetailsAnchor? { nil }

    static func reduce(value: inout NoteBannerDetailsAnchor?, nextValue: () -> NoteBannerDetailsAnchor?) {
        value = value ?? nextValue()
    }
}
