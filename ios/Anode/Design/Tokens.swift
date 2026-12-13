import SwiftUI

/// Spacing scale in points. Every padding and gap in the app comes from this list.
enum Space {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let s: CGFloat = 12
    static let m: CGFloat = 16
    static let l: CGFloat = 20
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32

    /// Horizontal margin of every full-width screen.
    static let page: CGFloat = m
}

/// Corner radii. Avatars are circles and chips are capsules, so they have no entry here.
enum Radius {
    static let badge: CGFloat = 4
    static let block: CGFloat = 8
    static let input: CGFloat = 10
}

/// Semantic colors. System colors follow the appearance automatically. The asset-catalog colors have
/// explicit light and dark variants chosen for contrast on both backgrounds.
enum Palette {
    static let accent = Color("BrandAccent")
    static let onAccent = Color("OnAccent")
    static let pin = Color("PinAccent")
    static let success = Color("SuccessTone")
    static let warning = Color("WarningTone")
    static let owner = Color("OwnerTone")
    static let destructive = Color(uiColor: .systemRed)

    static let background = Color(uiColor: .systemBackground)
    static let secondaryBackground = Color(uiColor: .secondarySystemBackground)
    static let groupedBackground = Color(uiColor: .systemGroupedBackground)
    static let surface = Color("SurfaceRaised")
    static let codeSurface = Color("CodeSurface")
    static let quoteRule = Color("QuoteRule")
    static let separator = Color(uiColor: .separator)

    static let text = Color(uiColor: .label)
    static let secondaryText = Color(uiColor: .secondaryLabel)
    static let tertiaryText = Color(uiColor: .tertiaryLabel)
}

/// Type scale. All entries are Dynamic Type text styles, so they grow with the user's setting.
enum AnodeFont {
    static let largeTitle = Font.largeTitle.weight(.bold)
    static let pageTitle = Font.title2.weight(.semibold)
    static let sectionTitle = Font.footnote.weight(.semibold)
    static let postTitle = Font.title3.weight(.semibold)
    static let rowTitle = Font.callout.weight(.semibold)
    static let body = Font.body
    static let comment = Font.callout
    static let secondary = Font.subheadline
    static let footnote = Font.footnote
    static let caption = Font.caption
    static let metadata = Font.caption
    static let code = Font.system(.footnote, design: .monospaced)
}

/// Line spacing added on top of the font's own leading.
enum Leading {
    static let reading: CGFloat = 5
    static let comment: CGFloat = 4
    static let title: CGFloat = 2
}

/// Custom content changes only. Navigation, tabs and sheets retain system transitions.
enum Motion {
    static func feedback(_ reduced: Bool) -> Animation? { reduced ? nil : .easeOut(duration: 0.16) }
    static func content(_ reduced: Bool) -> Animation? { reduced ? nil : .easeInOut(duration: 0.22) }
    static func list(_ reduced: Bool) -> Animation? { reduced ? nil : .easeInOut(duration: 0.24) }
}

extension View {
    /// Applies the font and the matching line spacing for long-form text.
    func readingText(_ font: Font = AnodeFont.body, spacing: CGFloat = Leading.reading) -> some View {
        self.font(font).lineSpacing(spacing)
    }
}
