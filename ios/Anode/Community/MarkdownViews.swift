import SwiftUI

/// Parsed Markdown is expensive to rebuild while scrolling, so results are kept in memory.
/// The caches hold value types only and NSCache evicts under memory pressure.
final class MarkdownCache: @unchecked Sendable {
    static let shared = MarkdownCache()

    private final class Box<Value>: NSObject {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    struct Document: Sendable {
        let blocks: [MarkdownBlock]
        let gallery: [URL]
    }

    private let documents: NSCache<NSString, Box<Document>> = {
        let cache = NSCache<NSString, Box<Document>>()
        cache.countLimit = 300
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    private let inline: NSCache<NSString, Box<AttributedString>> = {
        let cache = NSCache<NSString, Box<AttributedString>>()
        cache.countLimit = 3000
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    func document(for source: String) -> Document {
        let key = source as NSString
        if let hit = documents.object(forKey: key) { return hit.value }
        let blocks = MarkdownParser.parse(source)
        let parsed = Document(blocks: blocks, gallery: MarkdownBody.imageURLs(in: blocks))
        documents.setObject(Box(parsed), forKey: key, cost: source.utf8.count * 4 + blocks.count * 96)
        return parsed
    }

    func blocks(for source: String) -> [MarkdownBlock] { document(for: source).blocks }

    func releaseCachedContent() {
        documents.removeAllObjects()
        inline.removeAllObjects()
    }

    /// Prioritize the first viewport and an explicitly requested deep link.
    /// The view owns the remaining pass so navigation cancels obsolete work.
    @concurrent func prepareFloors(_ floors: [Floor], firstPass: Bool, target: Int64? = nil) async throws {
        for (index, floor) in floors.enumerated() {
            try Task.checkCancellation()
            let initial = index < 5 || floor.index == target
            guard initial == firstPass else { continue }
            try prepare(floor.replyTarget?.remainder ?? floor.markdown)
            if !firstPass { await Task.yield() }
        }
    }

    func inline(for text: String, build: () -> AttributedString) -> AttributedString {
        let key = text as NSString
        if let hit = inline.object(forKey: key) { return hit.value }
        let built = build()
        inline.setObject(Box(built), forKey: key, cost: text.utf8.count * 4)
        return built
    }

    /// Warm both caches before visible floors enter layout.
    func prepare(_ source: String) throws {
        try Task.checkCancellation()
        try prepare(blocks(for: source))
    }

    private func prepare(_ blocks: [MarkdownBlock]) throws {
        for block in blocks {
            try Task.checkCancellation()
            switch block {
            case .heading(_, let text), .paragraph(let text): _ = MarkdownInline.attributed(text)
            case .quote(let children), .details(_, let children): try prepare(children)
            case .tabs(let tabs): for tab in tabs { try prepare(tab.blocks) }
            case .list(_, _, let items): for item in items { try prepare(item.blocks) }
            case .table(let table):
                for text in table.header + table.rows.flatMap({ $0 }) { _ = MarkdownInline.attributed(text) }
            case .code, .rule, .image: break
            }
        }
    }
}

enum MarkdownInline {
    private static let literalTags = try! NSRegularExpression(pattern: #"<[^<>]{1,2048}>|!\[[^\]\n]*\]\([^\n]*?\)"#)
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static let references = try! NSRegularExpression(pattern: #"(?<![\w/])(?:@[\p{L}\p{N}_-]{1,48}|#\d{1,8}(?!\w))"#)
    /// Inline Markdown with whitespace kept, plus links for bare http and https addresses. Results are cached.
    static func attributed(_ text: String) -> AttributedString {
        MarkdownCache.shared.inline(for: text) { build(text) }
    }

    private static func build(_ text: String) -> AttributedString {
        let source = InlineContent.markdown(text)
        var result = (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        for run in result.runs {
            if let link = run.link, PollPlayback(link) == nil {
                result[run.range].link = ContentLinks.webURL(link.absoluteString)
            }
            if run.inlinePresentationIntent?.contains(.code) == true {
                result[run.range].font = .system(.subheadline, design: .monospaced)
                result[run.range].backgroundColor = Color(uiColor: .tertiarySystemFill)
            }
        }
        let plain = String(result.characters)
        let range = NSRange(plain.startIndex..., in: plain)
        // HTML left as text (including entity-encoded tags) must not gain active links or stickers.
        for match in literalTags.matches(in: plain, range: range) {
            guard let span = Range(match.range, in: plain),
                  let lower = AttributedString.Index(span.lowerBound, within: result),
                  let upper = AttributedString.Index(span.upperBound, within: result) else { continue }
            result[lower..<upper][MarkdownLiteralAttribute.self] = true
            result[lower..<upper].link = nil
        }
        func install(_ url: URL, at match: NSRange) {
            guard let textRange = Range(match, in: plain),
                  let lower = AttributedString.Index(textRange.lowerBound, within: result),
                  let upper = AttributedString.Index(textRange.upperBound, within: result),
                  result[lower..<upper].runs.allSatisfy({ $0.link == nil && $0.inlinePresentationIntent?.contains(.code) != true && $0[MarkdownLiteralAttribute.self] != true }) else { return }
            result[lower..<upper].link = url
        }
        if plain.localizedCaseInsensitiveContains("http"), let detector {
            for match in detector.matches(in: plain, range: range) {
                if let url = match.url, let safe = ContentLinks.webURL(url.absoluteString) { install(safe, at: match.range) }
            }
        }
        if plain.contains("@") || plain.contains("#") {
            for match in references.matches(in: plain, range: range) {
                guard let span = Range(match.range, in: plain) else { continue }
                let token = String(plain[span])
                let url = token.hasPrefix("@") ? ContentLinks.mention(String(token.dropFirst())) : ContentLinks.webURL(token)
                if let url { install(url, at: match.range) }
            }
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

/// Renders parsed Markdown blocks. `font` and `lineSpacing` decide the reading size, so a post and a
/// comment can share the same blocks with different density.
struct MarkdownBlocksView: View {
    let blocks: [MarkdownBlock]
    var font: Font = AnodeFont.body
    var lineSpacing: CGFloat = Leading.reading
    var gallery: [URL] = []
    let openImage: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            let cardIndex = blocks.firstIndex { block in
                if case .paragraph(let text) = block { return LinkPreviewCard.standalone(text) != nil }
                return false
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                if index == cardIndex, case .paragraph(let text) = block, let url = LinkPreviewCard.standalone(text) {
                    LinkPreviewCard(url: url, compact: lineSpacing < Leading.reading).id(url)
                } else { view(for: block) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .layoutPriority(1)
    }

    private func nested(_ inner: [MarkdownBlock]) -> MarkdownBlocksView {
        MarkdownBlocksView(blocks: inner, font: font, lineSpacing: lineSpacing, gallery: gallery, openImage: openImage)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            ForumText(MarkdownInline.attributed(text))
                .font(Self.headingFont(level))
                .lineSpacing(Leading.title)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, level <= 2 ? Space.xs : Space.xxs)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            let inline = MarkdownInline.attributed(text)
            ForumText(inline)
                .readingText(font, spacing: lineSpacing)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(InlineActions(value: inline))
        case .code(let language, let text):
            CodeBlock(language: language, text: text)
        case .quote(let inner):
            QuoteBlock { nested(inner) }
        case .details(let title, let children):
            DisclosureGroup {
                nested(children).padding(.vertical, Space.xs)
            } label: {
                ForumText(MarkdownInline.attributed(title)).font(font.weight(.medium))
            }
            .padding(Space.s)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityIdentifier("markdown.details")
        case .tabs(let tabs):
            MarkdownTabsView(tabs: tabs, font: font, lineSpacing: lineSpacing, gallery: gallery, openImage: openImage)
        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(Array(items.enumerated()), id: \.offset) { offset, item in
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        marker(ordered: ordered, number: start + offset, item: item)
                            .font(font)
                            .foregroundStyle(Palette.secondaryText)
                            // Nested text has priority 1. Reserve the symbol's actual
                            // Dynamic Type width before proposing space to that text.
                            .fixedSize(horizontal: !ordered || item.checked != nil, vertical: true)
                            .frame(minWidth: ordered ? 22 : 12, alignment: .trailing)
                            .layoutPriority(item.checked != nil || !ordered ? 2 : 0)
                        nested(item.blocks)
                    }
                }
            }
        case .table(let table):
            MarkdownTableView(table: table)
        case .rule:
            Divider().padding(.vertical, Space.xxs)
        case .image(let alt, let address):
            if let url = Self.imageURL(address) {
                PostImage(url: url, alt: alt) { openImage(url) }
            } else {
                Text(verbatim: "![\(alt)](\(address))").font(AnodeFont.footnote)
            }
        }
    }

    @ViewBuilder
    private func marker(ordered: Bool, number: Int, item: MarkdownListItem) -> some View {
        if let checked = item.checked {
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .foregroundStyle(checked ? Palette.accent : Palette.secondaryText)
                .accessibilityLabel(checked ? "已完成" : "未完成")
        } else if ordered {
            Text("\(number).").monospacedDigit()
        } else {
            Text("•")
        }
    }

    static func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .title2.weight(.bold)
        case 2: .title3.weight(.semibold)
        case 3: .headline
        default: .subheadline.weight(.semibold)
        }
    }

    nonisolated static func imageURL(_ address: String) -> URL? {
        guard let url = URL(string: address, relativeTo: ForumURL.home)?.absoluteURL, ImagePolicy.allows(url) else { return nil }
        return url
    }
}

private struct MarkdownTabsView: View {
    let tabs: [MarkdownTab]
    let font: Font
    let lineSpacing: CGFloat
    let gallery: [URL]
    let openImage: (URL) -> Void
    @State private var selection = 0

    var body: some View {
        MarkdownTabsPanel(tabs: tabs, selection: $selection, font: font, lineSpacing: lineSpacing,
                          gallery: gallery, openImage: openImage)
            .onChange(of: tabs.map(\.title)) { _, _ in selection = 0 }
    }
}

/// Titles scroll at regular sizes and wrap in a vertical selector at accessibility sizes. Only the
/// active section is mounted, so hidden report images do not start downloads.
struct MarkdownTabsPanel: View {
    let tabs: [MarkdownTab]
    @Binding var selection: Int
    var font: Font = AnodeFont.body
    var lineSpacing: CGFloat = Leading.reading
    var gallery: [URL] = []
    let openImage: (URL) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var selected: Int { tabs.indices.contains(selection) ? selection : 0 }

    var body: some View {
        if !tabs.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                tabStrip
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("markdown.tabs")

                Group {
                    if tabs[selected].blocks.isEmpty {
                        Text("此标签暂无内容").font(AnodeFont.footnote).foregroundStyle(Palette.secondaryText)
                    } else {
                        MarkdownBlocksView(blocks: tabs[selected].blocks, font: font, lineSpacing: lineSpacing,
                                           gallery: gallery, openImage: openImage)
                    }
                }
                .id(selected)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("markdown.tab.content")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var tabStrip: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(tabs.indices, id: \.self) { tabButton($0) }
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: Space.xs) {
                        ForEach(tabs.indices, id: \.self) { tabButton($0) }
                    }
                    .padding(.bottom, Space.xxs)
                }
                .onAppear { proxy.scrollTo(selected, anchor: .leading) }
                .onChange(of: selected) { _, index in
                    withAnimation(Motion.feedback(reduceMotion)) { proxy.scrollTo(index, anchor: .leading) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tabButton(_ index: Int) -> some View {
        Button { selection = index } label: {
            Text(verbatim: tabs[index].title)
                .font(AnodeFont.secondary.weight(.semibold))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, alignment: .leading)
                .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
                .frame(minHeight: 28, alignment: .leading)
                .padding(.horizontal, Space.s)
                .padding(.vertical, Space.xs)
                .foregroundStyle(selected == index ? Palette.accent : Palette.secondaryText)
                .background(selected == index ? Palette.accent.opacity(0.12) : Palette.secondaryBackground,
                            in: RoundedRectangle(cornerRadius: Radius.block))
                .overlay(alignment: .bottom) {
                    if selected == index { Capsule().fill(Palette.accent).frame(height: 2).padding(.horizontal, Space.s) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tabs[index].title)
        .accessibilityAddTraits(selected == index ? [.isSelected] : [])
        .accessibilityHint("切换报告内容")
        .accessibilityIdentifier("markdown.tab.\(index)")
        .id(index)
    }
}

/// A quoted passage: a thin rule on the left with regular reading contrast and no box around it.
struct QuoteBlock<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            RoundedRectangle(cornerRadius: 1.5).fill(Palette.quoteRule).frame(width: 3)
            content()
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An image inside a post. It reserves a stable height while loading so the text below does not jump.
struct PostImage: View {
    @Environment(Workspace.self) private var workspace
    let url: URL
    let alt: String
    let open: () -> Void

    private var reservedAspectRatio: CGFloat {
        let ratio = workspace.images.aspectRatio(for: url) ?? 0.75
        return min(max(ratio, 0.25), 4)
    }

    var body: some View {
        RemoteImage(url: url, maxPixel: 1400) {
            ZStack {
                Palette.secondaryBackground
                ProgressView()
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(reservedAspectRatio, contentMode: .fit)
        } failure: {
            HStack(spacing: Space.xs) {
                Image(systemName: "photo.badge.exclamationmark")
                Text(alt.isEmpty ? "图片无法加载" : "图片无法加载：\(alt)").lineLimit(1)
            }
            .font(AnodeFont.footnote)
            .foregroundStyle(Palette.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 180)
            .background(Palette.secondaryBackground)
        }
        .scaledToFit()
        .clipShape(RoundedRectangle(cornerRadius: Radius.block))
        .overlay(RoundedRectangle(cornerRadius: Radius.block).stroke(Palette.separator.opacity(0.4), lineWidth: 0.5))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityLabel(alt.isEmpty ? "图片" : "图片：\(alt)")
        .accessibilityAddTraits(.isButton)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Code with a header that names the language and copies the text.
struct CodeBlock: View {
    let language: String
    let text: String
    private let colored: [AttributedString]?
    @State private var copied = false

    init(language: String, text: String) {
        self.language = language
        self.text = text
        colored = AnsiText.lines(text)
    }

    private var dark: Bool { colored != nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(language.isEmpty ? "代码" : language.lowercased())
                    .font(.caption2.monospaced())
                    .foregroundStyle(dark ? Color.white.opacity(0.6) : Palette.secondaryText)
                Spacer()
                Button {
                    UIPasteboard.general.string = plainText
                    Haptics.success()
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.medium))
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(dark ? Color.white.opacity(0.75) : Palette.accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制代码")
            }
            .padding(.horizontal, Space.s)
            .padding(.vertical, 6)
            Divider().opacity(0.5)
            ScrollView(.horizontal, showsIndicators: false) {
                Group {
                    if let colored {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(colored.indices, id: \.self) { Text(colored[$0]).lineLimit(1).fixedSize() }
                        }
                    } else {
                        Text(text).font(AnodeFont.code).fixedSize(horizontal: true, vertical: true)
                    }
                }
                .textSelection(.enabled)
                .padding(Space.s)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(dark ? TerminalPalette.defaultBackground : Palette.codeSurface, in: RoundedRectangle(cornerRadius: Radius.block))
        .overlay(RoundedRectangle(cornerRadius: Radius.block).stroke(Palette.separator.opacity(0.4), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
    }

    private var plainText: String {
        guard let colored else { return text }
        return colored.map { String($0.characters) }.joined(separator: "\n")
    }
}

private struct MarkdownTableView: View {
    let table: MarkdownTable

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow { cells(table.header, header: true) }
                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                    GridRow { cells(row, header: false) }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: Radius.block).stroke(Palette.separator.opacity(0.6), lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: Radius.block))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cells(_ values: [String], header: Bool) -> some View {
        ForEach(Array(values.enumerated()), id: \.offset) { column, value in
            ForumText(MarkdownInline.attributed(value))
                .font(AnodeFont.secondary.weight(header ? .semibold : .regular))
                .multilineTextAlignment(textAlignment(column))
                .frame(minWidth: 56, maxWidth: 260, alignment: frameAlignment(column))
                .padding(.horizontal, Space.s).padding(.vertical, 6)
                .background(header ? Palette.secondaryBackground : Color.clear)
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
