import SwiftUI

enum MarkdownInline {
    /// Inline Markdown with whitespace kept, plus links for bare http and https addresses.
    static func attributed(_ text: String) -> AttributedString {
        var result = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        for run in result.runs {
            if let link = run.link, !["http", "https"].contains(link.scheme?.lowercased() ?? "") {
                result[run.range].link = nil
            }
            if run.inlinePresentationIntent?.contains(.code) == true {
                result[run.range].font = .system(.body, design: .monospaced)
                result[run.range].backgroundColor = Color(uiColor: .tertiarySystemFill)
            }
        }
        let plain = String(result.characters)
        guard plain.contains("http"), let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return result
        }
        let range = NSRange(plain.startIndex..., in: plain)
        for match in detector.matches(in: plain, options: [], range: range) {
            guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  let textRange = Range(match.range, in: plain),
                  let lower = AttributedString.Index(textRange.lowerBound, within: result),
                  let upper = AttributedString.Index(textRange.upperBound, within: result),
                  result[lower..<upper].runs.allSatisfy({ $0.link == nil }) else { continue }
            result[lower..<upper].link = url
        }
        return result
    }
}

enum AnsiText {
    /// Renders text that contains escape sequences as colored lines, or returns nil for plain text.
    static func lines(_ text: String, fontSize: CGFloat = 12) -> [AttributedString]? {
        guard text.contains("\u{1B}[") else { return nil }
        let rawLines = text.components(separatedBy: "\n")
        let columns = min(240, max(20, rawLines.map(\.count).max() ?? 20))
        var emulator = TerminalEmulator(columns: columns, rows: min(1000, rawLines.count + 1))
        emulator.feed(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n"))
        var lines = emulator.transcript
        while let last = lines.last, last.allSatisfy(\.isBlank) { lines.removeLast() }
        return lines.map { TerminalRenderer.attributed($0, fontSize: fontSize) }
    }
}

struct MarkdownBlocksView: View {
    let blocks: [MarkdownBlock]
    let openImage: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(MarkdownInline.attributed(text))
                .font(Self.headingFont(level)).fontWeight(.semibold)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(MarkdownInline.attributed(text)).textSelection(.enabled)
        case .code(_, let text):
            CodeBlockView(text: text)
        case .quote(let inner):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(.tertiary).frame(width: 3)
                MarkdownBlocksView(blocks: inner, openImage: openImage).foregroundStyle(.secondary)
            }
        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { offset, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        marker(ordered: ordered, number: start + offset, item: item)
                        MarkdownBlocksView(blocks: item.blocks, openImage: openImage)
                    }
                }
            }
        case .table(let table):
            MarkdownTableView(table: table)
        case .rule:
            Divider()
        case .image(let alt, let address):
            if let url = Self.imageURL(address) {
                Button(alt.isEmpty ? "查看图片" : "查看图片：\(alt)", systemImage: "photo") { openImage(url) }
                    .buttonStyle(.bordered)
            } else {
                Text(MarkdownInline.attributed("![\(alt)](\(address))"))
            }
        }
    }

    @ViewBuilder
    private func marker(ordered: Bool, number: Int, item: MarkdownListItem) -> some View {
        if let checked = item.checked {
            Image(systemName: checked ? "checkmark.square" : "square").accessibilityLabel(checked ? "已完成" : "未完成")
        } else if ordered {
            Text("\(number).").monospacedDigit()
        } else {
            Text("•")
        }
    }

    static func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .title2
        case 2: .title3
        case 3: .headline
        default: .subheadline
        }
    }

    static func imageURL(_ address: String) -> URL? {
        guard let url = URL(string: address, relativeTo: ForumURL.home)?.absoluteURL, url.scheme == "https" else { return nil }
        return url
    }
}

private struct CodeBlockView: View {
    let text: String
    private let colored: [AttributedString]?

    init(text: String) {
        self.text = text
        colored = AnsiText.lines(text)
    }

    var body: some View {
        ScrollView(.horizontal) {
            if let colored {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(colored.indices, id: \.self) { Text(colored[$0]).lineLimit(1).fixedSize() }
                }
                .padding(10)
                .textSelection(.enabled)
            } else {
                Text(text).font(.system(.footnote, design: .monospaced)).textSelection(.enabled).padding(10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colored == nil ? AnyShapeStyle(.quaternary) : AnyShapeStyle(TerminalPalette.defaultBackground),
                    in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct MarkdownTableView: View {
    let table: MarkdownTable

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow { cells(table.header, header: true) }
                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                    GridRow { cells(row, header: false) }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private func cells(_ values: [String], header: Bool) -> some View {
        ForEach(Array(values.enumerated()), id: \.offset) { column, value in
            Text(MarkdownInline.attributed(value))
                .fontWeight(header ? .semibold : .regular)
                .multilineTextAlignment(textAlignment(column))
                .frame(minWidth: 56, maxWidth: 260, alignment: frameAlignment(column))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(header ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear))
                .overlay(alignment: .bottom) { Divider() }
                .gridColumnAlignment(horizontalAlignment(column))
        }
    }

    private func alignment(_ column: Int) -> MarkdownTable.Alignment {
        column < table.alignments.count ? table.alignments[column] : .leading
    }

    private func textAlignment(_ column: Int) -> TextAlignment {
        switch alignment(column) { case .leading: .leading; case .center: .center; case .trailing: .trailing }
    }

    private func frameAlignment(_ column: Int) -> Alignment {
        switch alignment(column) { case .leading: .leading; case .center: .center; case .trailing: .trailing }
    }

    private func horizontalAlignment(_ column: Int) -> HorizontalAlignment {
        switch alignment(column) { case .leading: .leading; case .center: .center; case .trailing: .trailing }
    }
}
