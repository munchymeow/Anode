import SwiftUI

/// Draws the scrollback and the live screen of a terminal session on a black grid.
struct TerminalScreenView: View {
    static let inset: CGFloat = 6
    static let metrics: (width: CGFloat, height: CGFloat) = {
        let font = UIFont.monospacedSystemFont(ofSize: TerminalSession.fontSize, weight: .regular)
        return (("M" as NSString).size(withAttributes: [.font: font]).width, ceil(font.lineHeight))
    }()

    let terminal: TerminalSession

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !terminal.emulator.usingAlternateScreen {
                        ForEach(terminal.historyLines.indices, id: \.self) {
                            TerminalRowView(line: terminal.historyLines[$0])
                        }
                    }
                    ForEach(terminal.screenLines.indices, id: \.self) {
                        TerminalRowView(line: terminal.screenLines[$0])
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, Self.inset)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: terminal.revision) { reader.scrollTo("end", anchor: .bottom) }
        }
        .background(TerminalPalette.defaultBackground)
    }
}

struct TerminalRowView: View {
    let line: AttributedString

    var body: some View {
        Text(line)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: TerminalScreenView.metrics.height,
                   maxHeight: TerminalScreenView.metrics.height, alignment: .leading)
    }
}
