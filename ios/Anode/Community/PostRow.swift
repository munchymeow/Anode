import SwiftUI

/// Shared navigation and local actions for feed and search results.
struct TopicListRow: View {
    @Environment(Workspace.self) private var workspace
    let topic: Topic
    var onSelect: ((Topic) -> Void)?

    private var saved: Bool { workspace.favoriteIDs.contains(topic.id) }

    var body: some View {
        Group {
            if let onSelect {
                Button { onSelect(topic) } label: { PostRow(topic: topic, saved: saved).equatable() }.buttonStyle(.plain)
            } else {
                NavigationLink { TopicDestination(topic: topic) } label: { PostRow(topic: topic, saved: saved).equatable() }
            }
        }
        .accessibilityIdentifier("topic.\(topic.id)")
        .listRowInsets(EdgeInsets(top: 0, leading: Space.page, bottom: 0, trailing: Space.page))
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button { workspace.favorite(topic); Haptics.success() } label: {
                Label(saved ? "取消收藏" : "收藏", systemImage: saved ? "bookmark.slash" : "bookmark")
            }
            .tint(Palette.accent)
        }
        .contextMenu {
            Button(saved ? "移除本地收藏" : "保存到本地收藏", systemImage: saved ? "bookmark.slash" : "bookmark") {
                workspace.favorite(topic)
            }
            ShareLink(item: topic.webURL) { Label("分享", systemImage: "square.and.arrow.up") }
            Button("复制链接", systemImage: "link") { UIPasteboard.general.url = topic.webURL }
        }
    }
}

/// Defer detail state construction until the navigation destination is presented.
private struct TopicDestination: View {
    let topic: Topic
    var body: some View { ThreadView(topic: topic) }
}

/// One topic in the feed. The title leads, then the author line, then the counts.
struct PostRow: View, Equatable {
    @Environment(Workspace.self) private var workspace
    let topic: Topic
    var saved = false

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.topic == rhs.topic && lhs.saved == rhs.saved }

    private var boardName: String {
        workspace.boardNames[topic.board] ?? topic.board
    }

    var body: some View {
        let activity = topic.activity.map { ForumDate.display($0) }
        HStack(alignment: .top, spacing: Space.s) {
            UserAvatar(name: topic.author, path: topic.avatarPath, size: 34)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: Space.xxs) {
                ForumText(topic.title)
                    .font(AnodeFont.rowTitle)
                    .foregroundStyle(Palette.text)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                TopicAccessBadge(topic: topic)
                if !topic.excerpt.isEmpty {
                    ForumText(topic.excerpt)
                        .font(AnodeFont.footnote)
                        .foregroundStyle(Palette.secondaryText)
                        .lineLimit(2)
                }
                PostMetadata(topic: topic, boardName: boardName, activity: activity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
        }
        .padding(.vertical, Space.s)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText(activity: activity))
    }

    private func accessibilityText(activity: String?) -> String {
        var parts = [topic.title]
        if topic.pinned { parts.append("置顶") }
        if let requirement = topic.readingRequirementDescription { parts.append(requirement) }
        if !boardName.isEmpty { parts.append(boardName) }
        if !topic.author.isEmpty { parts.append(topic.author) }
        if let activity { parts.append(activity) }
        if let replies = topic.replies { parts.append("\(replies) 条回复") }
        if let views = topic.views { parts.append("\(views) 次浏览") }
        if saved { parts.append("已收藏") }
        return parts.joined(separator: "，")
    }
}

/// The author line and the counters under a topic title.
struct PostMetadata: View {
    let topic: Topic
    let boardName: String

    let activity: String?

    var body: some View {
        MetadataLayout {
            identity
            counters
        }
        .font(AnodeFont.metadata)
        .foregroundStyle(Palette.secondaryText)
    }

    private var identity: some View {
        HStack(spacing: 6) {
            if topic.pinned {
                Image(systemName: "pin.fill").imageScale(.small).foregroundStyle(Palette.pin)
            }
            if !boardName.isEmpty { TopicTag(title: boardName) }
            if !topic.author.isEmpty {
                Text(topic.author)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                    .accessibilityLabel("作者 \(topic.author)")
            }
            if let activity {
                Text("·").accessibilityHidden(true)
                Text(activity).lineLimit(1).fixedSize()
            }
        }
    }

    private var counters: some View {
        HStack(spacing: Space.s) {
            CountLabel(systemImage: "eye", value: topic.views)
            CountLabel(systemImage: "bubble.left", value: topic.replies)
        }
    }
}

/// Measure the two groups once, sharing them between the inline and wrapped layouts.
/// SwiftUI refreshes the cache when the subviews or their environment change.
private struct MetadataLayout: Layout {
    struct Measurements {
        let identity: CGSize
        let counts: CGSize

        var inlineWidth: CGFloat { identity.width + (counts.width > 0 ? Space.xs + Space.xxs + counts.width : 0) }
        func wraps(at width: CGFloat) -> Bool { counts.width > 0 && inlineWidth > width }
    }

    func makeCache(subviews: Subviews) -> Measurements {
        Measurements(identity: subviews[0].sizeThatFits(.unspecified), counts: subviews[1].sizeThatFits(.unspecified))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Measurements) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? cache.inlineWidth
        let height = cache.wraps(at: width) ? cache.identity.height + Space.xxs + cache.counts.height
                                            : max(cache.identity.height, cache.counts.height)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Measurements) {
        let wrapped = cache.wraps(at: bounds.width)
        let identityWidth = min(bounds.width, cache.identity.width)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: wrapped ? bounds.minY : bounds.midY - cache.identity.height / 2),
                          proposal: ProposedViewSize(width: identityWidth, height: cache.identity.height))
        subviews[1].place(at: CGPoint(x: wrapped ? bounds.minX : bounds.maxX - cache.counts.width,
                                      y: wrapped ? bounds.maxY - cache.counts.height : bounds.midY - cache.counts.height / 2),
                          proposal: ProposedViewSize(cache.counts))
    }
}

/// A horizontally scrolling strip of boards. Selecting one filters the feed.
struct BoardStrip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let boards: [Board]
    @Binding var selection: Board

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.xs) {
                    ForEach(boards) { board in
                        ChoiceChip(title: board.name, selected: board == selection) {
                            Haptics.selection()
                            selection = board
                        }
                        .accessibilityIdentifier("feed.board.\(board.id)")
                        .id(board.id)
                    }
                }
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.xs)
            }
            .onChange(of: selection) { _, value in
                withAnimation(Motion.content(reduceMotion)) { reader.scrollTo(value.id, anchor: .center) }
            }
        }
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Shared reading permission for feeds, search, saved posts, profiles and headers.
struct TopicAccessBadge: View {
    let topic: Topic

    var body: some View {
        if let title = topic.readingRequirement {
            Label(title, systemImage: "lock.fill")
                .font(AnodeFont.metadata)
                .foregroundStyle(Palette.warning)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(topic.readingRequirementDescription ?? title)
                .accessibilityIdentifier("topic.access.\(topic.id)")
        }
    }
}
