import SwiftUI
import QuillDesignTokens

/// The sync step's picture, the iPhone app's (#1029): a Mac with an iPhone
/// in front. Every eight seconds a note made on the iPhone comes in at the
/// top of its list, pushing the others down with a short glow, and then in
/// the Mac's. Only what the screens show fades at the end; the devices stay.
/// The screens are always dark.
struct SetupSyncDevices: View {
    @Environment(\.colorScheme) private var colorScheme

    private static let screen = Color(white: 0.11)
    private static let sidebar = Color(white: 0.14)
    private static let gray = Color(white: 0.63)
    private static let white = Color(white: 0.96)

    private struct Note {
        let title: String
        let date: String
        let preview: String
    }

    private var notes: [Note] {
        [
            Note(title: localizedCatalogString("Weekly Planning"), date: localizedCatalogString("Tue, Dec 23 · 2:00 PM"),
                 preview: localizedCatalogString("We'll focus on the new version.")),
            Note(title: localizedCatalogString("Design Review"), date: localizedCatalogString("Mon, Dec 22 · 10:00 AM"),
                 preview: localizedCatalogString("We started with the onboarding copy.")),
            Note(title: localizedCatalogString("Café Owner Interview"), date: localizedCatalogString("Wed, Dec 17 · 4:40 PM"),
                 preview: localizedCatalogString("When did you open? Six years ago.")),
            Note(title: localizedCatalogString("Behavioral Economics, Week 3"), date: localizedCatalogString("Tue, Dec 16 · 10:00 AM"),
                 preview: localizedCatalogString("Loss aversion and anchoring.")),
        ]
    }

    var body: some View {
        let frameColor = Color(white: colorScheme == .dark ? 0.35 : 0.225)
        SetupLoop(period: 8, still: 0.7) { t in
            let contents = setupPart(t, 0, 0.08) * (1 - setupPart(t, 0.82, 0.92))
            ZStack(alignment: .topLeading) {
                laptop(t, contents: contents, frameColor: frameColor)
                phone(t, contents: contents, frameColor: frameColor).offset(x: 288, y: 10)
            }
            .frame(width: 400, height: 216, alignment: .topLeading)
        }
        .accessibilityHidden(true)
    }

    private func laptop(_ t: Double, contents: Double, frameColor: Color) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 14, bottomLeadingRadius: 4, bottomTrailingRadius: 4, topTrailingRadius: 14, style: .continuous
        )
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                list(t, scale: 1, rowHeight: 38, growsAt: 0.35, selectsSecond: true)
                    .opacity(contents)
                    .padding(.horizontal, 4)
                    .padding(.top, 8)
                    .frame(width: 128)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(Self.sidebar)
                openNote
                    .opacity(contents)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: 306, height: 174)
            .background(Self.screen)
            .clipped()
            .padding(6)
            .background(Color(white: colorScheme == .dark ? 0.285 : 0.175))
            .clipShape(shape)
            .shadow(color: .black.opacity(0.24), radius: 20, y: 18)
            UnevenRoundedRectangle(
                topLeadingRadius: 2, bottomLeadingRadius: 9, bottomTrailingRadius: 9, topTrailingRadius: 2, style: .continuous
            )
            .fill(frameColor)
            .frame(width: 346, height: 9)
            .offset(x: -14, y: 186)
        }
    }

    private func phone(_ t: Double, contents: Double, frameColor: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return ZStack(alignment: .top) {
            Self.screen
            list(t, scale: 1.08, rowHeight: 41, growsAt: 0.15)
                .opacity(contents)
                .padding(.horizontal, 4)
                .padding(.top, 20)
            Capsule().fill(.black).frame(width: 30, height: 8).padding(.top, 5)
        }
        .frame(width: 104, height: 198, alignment: .top)
        .clipShape(RoundedRectangle(cornerRadius: QuillRadius.radius18, style: .continuous))
        .padding(4)
        .background(frameColor, in: shape)
        .shadow(color: .black.opacity(0.34), radius: 18, x: -10, y: 18)
    }

    private func list(
        _ t: Double, scale: CGFloat, rowHeight: CGFloat, growsAt: Double, selectsSecond: Bool = false
    ) -> some View {
        let grown = setupPart(t, growsAt, growsAt + 0.1)
        let glowsAt = growsAt + 0.13
        let glow = t < glowsAt ? setupPart(t, glowsAt - 0.1, glowsAt) : 1 - setupPart(t, glowsAt, glowsAt + 0.22)
        return VStack(spacing: 0) {
            // The new note's room grows from nothing, pushing the rest down.
            row(notes[0], scale: scale, height: rowHeight, fill: Color(red: 10 / 255, green: 132 / 255, blue: 1).opacity(0.32 * glow))
                .frame(height: rowHeight * grown, alignment: .top)
                .clipped()
                .opacity(grown)
            row(notes[1], scale: scale, height: rowHeight, fill: .white.opacity(selectsSecond ? 0.1 : 0))
            row(notes[2], scale: scale, height: rowHeight, fill: .clear)
            row(notes[3], scale: scale, height: rowHeight, fill: .clear)
        }
    }

    private func row(_ note: Note, scale: CGFloat, height: CGFloat, fill: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            pictured(note.date, 6.6 * scale).foregroundStyle(Self.gray)
            pictured(note.title, 8.6 * scale, .semibold).foregroundStyle(Self.white)
            pictured(note.preview, 7 * scale).foregroundStyle(Self.gray)
        }
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height)
        .background(fill, in: RoundedRectangle(cornerRadius: QuillRadius.radius6, style: .continuous))
    }

    /// The note open on the Mac, with who said what.
    private var openNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            pictured(notes[1].title, 13, .bold).foregroundStyle(Self.white)
            pictured(localizedCatalogString("Jordan"), 8, .semibold)
                .foregroundStyle(Color(red: 207 / 255, green: 155 / 255, blue: 245 / 255))
            pictured(notes[1].preview, 9).foregroundStyle(Color(white: 0.82))
            pictured(localizedCatalogString("Alex"), 8, .semibold)
                .foregroundStyle(Color(red: 95 / 255, green: 220 / 255, blue: 127 / 255))
            pictured(localizedCatalogString("Buttons will match the app."), 9).foregroundStyle(Color(white: 0.82))
        }
        .lineLimit(1)
    }

    /// Text in a drawing of a small screen: a picture, not something to read.
    private func pictured(_ text: String, _ size: CGFloat, _ weight: Font.Weight = .regular) -> Text {
        Text(text).font(.system(size: size, weight: weight))
    }
}
