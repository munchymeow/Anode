import SwiftUI

/// The title block at the top of a thread.
struct ThreadHeader: View {
    let title: String
    let board: String
    let views: Int64?
    let collections: Int64?
    let replies: Int64?
    var pinned = false
    var locked = false
    var requiredRank: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            ForumText(title)
                .font(AnodeFont.postTitle)
                .lineSpacing(Leading.title)
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("thread.title")
            TopicAccessBadge(topic: Topic(id: 0, title: title, requiredRank: requiredRank))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.s) {
                    metadata
                }
                VStack(alignment: .leading, spacing: Space.xs) {
                    metadata
                }
            }
            .font(AnodeFont.metadata)
            .foregroundStyle(Palette.secondaryText)
        }
        .padding(.horizontal, Space.page)
        .padding(.top, Space.s)
        .padding(.bottom, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var metadata: some View {
        if !board.isEmpty { TopicTag(title: board) }
        if pinned { Label("置顶", systemImage: "pin.fill").labelStyle(.titleAndIcon).foregroundStyle(Palette.pin) }
        if locked { Label("已锁定", systemImage: "lock.fill").foregroundStyle(Palette.warning) }
        CountLabel(systemImage: "eye", value: views)
        CountLabel(systemImage: "bubble.left", value: replies)
        CountLabel(systemImage: "star", value: collections)
    }
}

/// Everything a floor can do. The thread screen owns the effects.
struct FloorActions {
    var react: (_ segment: String) -> Void = { _ in }
    var reply: () -> Void = {}
    var edit: (() -> Void)?
    var remember: () -> Void = {}
    var jump: (_ floor: Int64) -> Bool = { _ in false }
    var copy: () -> Void = {}
}

/// Splits a leading "@name #12" reference from a reply so it can be shown as a pointer to the quoted floor.
struct ReplyTarget: Equatable {
    let name: String
    let floor: Int64
    let remainder: String

    static func parse(_ markdown: String) -> ReplyTarget? {
        guard markdown.utf8.contains(64), markdown.utf8.contains(35) else { return nil } // @ and #
        // The site can prepend an invisible layout character or a non-breaking space before a reply.
        let normalized = markdown
            .replacingOccurrences(of: "\u{feff}", with: "")
            .replacingOccurrences(of: "\u{200b}", with: "")
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let firstBreak = normalized.firstIndex(of: "\n") else { return parseLine(normalized, rest: "") }
        let line = String(normalized[..<firstBreak]).trimmingCharacters(in: .whitespaces)
        let rest = String(normalized[normalized.index(after: firstBreak)...])
            .trimmingCharacters(in: .newlines)
        return parseLine(line, rest: rest)
    }

    private static func parseLine(_ line: String, rest: String) -> ReplyTarget? {
        let pattern = #"^@([^\s#]+)\s+#(\d+)(?:[ \t]*[:：])?[ \t]*"#
        guard let range = line.range(of: pattern, options: .regularExpression) else { return nil }
        let match = String(line[range])
        guard let hash = match.range(of: #"#\d+"#, options: .regularExpression),
              let floor = Int64(match[hash].dropFirst()) else { return nil }
        let name = match.drop(while: { $0.isWhitespace || $0 == "@" }).prefix { !$0.isWhitespace }
        let inline = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        let remainder = inline.isEmpty ? rest : inline + (rest.isEmpty ? "" : "\n" + rest)
        return ReplyTarget(name: String(name), floor: floor, remainder: remainder)
    }
}

extension Floor {
    var replyTarget: ReplyTarget? { index == 0 ? nil : ReplyTarget.parse(markdown) }
}

/// One floor. The first floor is the post itself and gets the larger reading size.
struct FloorRow: View {
    let floor: Floor
    let isMain: Bool
    let ownerID: Int64?
    let canReply: Bool
    let canReact: Bool
    let actions: FloorActions
    @State private var expanded = false

    private var isOwner: Bool { floor.isOP == true || (ownerID != nil && floor.authorID == ownerID) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            let target = floor.replyTarget
            header
            if let target { replyChip(target) }
            content(target?.remainder ?? floor.markdown)
            footer
        }
        .padding(.horizontal, Space.page)
        .padding(.top, isMain ? Space.xs : Space.s)
        .padding(.bottom, isMain ? Space.s : Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isMain ? Palette.background : Color.clear)
        .contextMenu { menuItems }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(spacing: Space.xs) {
            if let id = floor.authorID {
                NavigationLink { ProfileView(id: id) } label: { identity }
                    .buttonStyle(.plain)
            } else {
                identity
            }
            Spacer(minLength: Space.xxs)
            Button { actions.remember() } label: {
                Text(isMain ? "主帖" : "#\(floor.index)")
                    .font(AnodeFont.metadata.monospacedDigit())
                    .foregroundStyle(Palette.tertiaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isMain ? "主帖" : "第 \(floor.index) 楼")
        }
    }

    private var identity: some View {
        HStack(spacing: Space.xs) {
            UserAvatar(name: floor.author, path: floor.avatar ?? floor.authorID.map { "/avatar/\($0).png" }, size: isMain ? 36 : 28)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(floor.author)
                        .font(AnodeFont.secondary.weight(.semibold))
                        .foregroundStyle(floor.isMe == true ? Palette.accent : Palette.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                    if isOwner { UserBadge(title: "楼主", tone: Palette.owner) }
                    ForEach(Array((floor.roles ?? []).prefix(2)), id: \.self) { UserBadge(title: $0) }
                    if floor.pinnedFloor == true { Image(systemName: "pin.fill").imageScale(.small).foregroundStyle(Palette.pin) }
                    if floor.hot == true { Image(systemName: "flame.fill").imageScale(.small).foregroundStyle(Palette.warning) }
                }
                if let created = floor.created {
                    Text(ForumDate.display(created))
                        .font(AnodeFont.metadata).foregroundStyle(Palette.secondaryText)
                } else if !floor.date.isEmpty {
                    Text(floor.date).font(AnodeFont.metadata).foregroundStyle(Palette.secondaryText)
                }
            }
        }
        .contentShape(Rectangle())
    }

    private func replyChip(_ target: ReplyTarget) -> some View {
        Button {
            if actions.jump(target.floor) { Haptics.selection() }
        } label: {
            Label("回复 #\(target.floor) @\(target.name)", systemImage: "arrowshape.turn.up.left")
                .font(AnodeFont.metadata)
                .foregroundStyle(Palette.accent)
                .padding(.horizontal, Space.xs)
                .padding(.vertical, 3)
                .background(Palette.accent.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("回复第 \(target.floor) 楼的 \(target.name)")
    }

    @ViewBuilder private func content(_ markdown: String) -> some View {
        if isMain {
            MarkdownBody(markdown: markdown, font: AnodeFont.body, lineSpacing: Leading.reading)
        } else {
            CollapsibleContent(expanded: $expanded) {
                MarkdownBody(markdown: markdown, font: AnodeFont.comment, lineSpacing: Leading.comment)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: Space.m) {
            if canReact {
                reactionButton("点赞", image: "hand.thumbsup", count: floor.upvotes, segment: "upvote")
                reactionButton("加鸡腿", image: "gift", count: floor.likes, segment: "like")
            } else {
                CountLabel(systemImage: "hand.thumbsup", value: floor.upvotes.flatMap { $0 > 0 ? $0 : nil })
                CountLabel(systemImage: "gift", value: floor.likes.flatMap { $0 > 0 ? $0 : nil })
            }
            if canReply {
                Button { actions.reply() } label: {
                    Label("回复", systemImage: "arrowshape.turn.up.left").font(AnodeFont.metadata)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.secondaryText)
            }
            Spacer()
            Menu { menuItems } label: {
                Image(systemName: "ellipsis").frame(width: 32, height: 24).contentShape(Rectangle())
            }
            .foregroundStyle(Palette.secondaryText)
            .accessibilityLabel("更多操作")
        }
        .font(AnodeFont.metadata)
        .padding(.top, Space.xxs)
    }

    private func reactionButton(_ title: String, image: String, count: Int64?, segment: String) -> some View {
        Button { actions.react(segment) } label: {
            HStack(spacing: 3) {
                Image(systemName: image).imageScale(.small)
                if let count, count > 0 { Text(CountFormat.short(count)).monospacedDigit() }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.secondaryText)
        .accessibilityLabel(title + (count.map { "，\($0)" } ?? ""))
    }

    @ViewBuilder private var menuItems: some View {
        if canReply { Button("回复", systemImage: "arrowshape.turn.up.left", action: actions.reply) }
        if canReact {
            Button("点赞", systemImage: "hand.thumbsup") { actions.react("upvote") }
            Button("加鸡腿", systemImage: "gift") { actions.react("like") }
            Button("反对", systemImage: "hand.thumbsdown") { actions.react("dislike") }
        }
        if let edit = actions.edit { Button("编辑", systemImage: "pencil", action: edit) }
        Button("复制正文", systemImage: "doc.on.doc", action: actions.copy)
        Button("记住阅读位置", systemImage: "bookmark", action: actions.remember)
    }
}

/// Clips a long comment and offers to show the rest. Short content is untouched.
struct CollapsibleContent<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static var limit: CGFloat { 260 }
    @Binding var expanded: Bool
    @ViewBuilder var content: () -> Content
    @State private var needsCollapse = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            content()
                .onGeometryChange(for: Bool.self) { [threshold = Self.limit + 80] proxy in
                    proxy.size.height > threshold
                } action: { exceedsLimit in
                    // The clipped proposal must not toggle the measured state back.
                    if exceedsLimit { needsCollapse = true }
                }
                .frame(maxHeight: needsCollapse && !expanded ? Self.limit : nil, alignment: .top)
                .clipped()
                .overlay(alignment: .bottom) {
                    if needsCollapse && !expanded {
                        LinearGradient(colors: [Palette.background.opacity(0), Palette.background], startPoint: .top, endPoint: .bottom)
                            .frame(height: 56)
                            .allowsHitTesting(false)
                    }
                }
            if needsCollapse {
                Button(expanded ? "收起" : "展开全文") {
                    withAnimation(Motion.content(reduceMotion)) { expanded.toggle() }
                }
                .font(AnodeFont.metadata.weight(.medium))
                .foregroundStyle(Palette.accent)
                .buttonStyle(.plain)
                .padding(.vertical, Space.xxs)
            }
        }
    }
}

/// Reply, save, share and page position in one bar that stays within thumb reach.
struct ThreadActionBar: View {
    @ScaledMetric(relativeTo: .subheadline) private var replyHeight: CGFloat = 36
    let replyTitle: String
    var replyEnabled = true
    let saved: Bool
    let collected: Bool?
    let page: Int
    let pages: Int
    let shareURL: URL
    let reply: () -> Void
    let toggleSaved: () -> Void
    let toggleCollected: () -> Void
    let pickPage: () -> Void

    var body: some View {
        HStack(spacing: Space.s) {
            Button(action: reply) {
                HStack {
                    Image(systemName: "square.and.pencil")
                    Text(replyTitle).foregroundStyle(Palette.secondaryText)
                    Spacer(minLength: 0)
                }
                .font(AnodeFont.secondary)
                .padding(.horizontal, Space.s)
                .frame(minHeight: replyHeight)
                .background(Palette.secondaryBackground, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(replyTitle)
            .disabled(!replyEnabled)
            if pages > 1 {
                Button(action: pickPage) {
                    Text("\(page)/\(pages)").font(AnodeFont.metadata.monospacedDigit())
                        .padding(.horizontal, Space.xs).frame(height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("第 \(page) 页，共 \(pages) 页，跳转")
            }
            barButton(saved ? "bookmark.fill" : "bookmark", label: saved ? "移除本地收藏" : "保存到本地收藏", action: toggleSaved)
                .foregroundStyle(saved ? Palette.accent : Palette.text)
            ShareLink(item: shareURL) { Image(systemName: "square.and.arrow.up").frame(width: 36, height: 36) }
                .accessibilityLabel("分享")
        }
        .padding(.horizontal, Space.page)
        .padding(.vertical, Space.xs)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func barButton(_ image: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: image).frame(width: 36, height: 36) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

/// Previous and next page controls shown after the last floor of a page.
struct PageFooter: View {
    let page: Int
    let pages: Int
    let busy: Bool
    let go: (Int) -> Void

    var body: some View {
        HStack {
            Button("上一页", systemImage: "chevron.left") { go(page - 1) }.disabled(page <= 1 || busy)
            Spacer()
            Text("第 \(page) / \(pages) 页").font(AnodeFont.metadata.monospacedDigit()).foregroundStyle(Palette.secondaryText)
            Spacer()
            Button { go(page + 1) } label: { Label("下一页", systemImage: "chevron.right").labelStyle(TrailingIconStyle()) }
                .disabled(page >= pages || busy)
        }
        .font(AnodeFont.secondary)
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.horizontal, Space.page)
        .padding(.vertical, Space.m)
    }
}

private struct TrailingIconStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon }
    }
}
