import SwiftUI
import UIKit

struct CommunityHome: View {
    @Binding var board: Board
    var isActive = true
    var refreshRevision = 0
    let scrollPosition: FeedScrollPosition
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selected: Topic?

    var body: some View {
        if sizeClass == .regular {
            NavigationSplitView {
                FeedView(board: $board, isActive: isActive, refreshRevision: refreshRevision,
                         scrollPosition: scrollPosition, onSelect: { selected = $0 })
            } detail: {
                NavigationStack {
                    if let selected { ThreadView(topic: selected).id(selected.id) }
                    else { ContentUnavailableView("选择帖子", systemImage: "doc.text") }
                }
            }
        } else {
            NavigationStack {
                FeedView(board: $board, isActive: isActive, refreshRevision: refreshRevision,
                         scrollPosition: scrollPosition)
            }
        }
    }
}

struct FeedRequest: Hashable {
    let board: Board
    let sort: FeedSort
}

/// Compute once per List evaluation, not once for every row/background/onAppear.
struct FeedPresentation {
    let topics: [Topic]
    let pinnedCount: Int
    let paginationIDs: Set<Int64>

    init(topics: [Topic], mutedTerms: [String], hidePinned: Bool) {
        var pinned: [Topic] = [], ordinary: [Topic] = []
        for topic in topics {
            if !mutedTerms.isEmpty {
                let text = topic.title + "\n" + topic.excerpt
                if mutedTerms.contains(where: { text.localizedCaseInsensitiveContains($0) }) { continue }
            }
            if topic.pinned { pinned.append(topic) } else { ordinary.append(topic) }
        }
        pinnedCount = pinned.count
        self.topics = hidePinned ? ordinary : pinned + ordinary
        paginationIDs = Set(self.topics.suffix(6).map(\.id))
    }
}

/// One query's retained pages. A first-page refresh never invalidates the pagination cursor.
struct FeedSnapshot {
    var topics: [Topic] = []
    var pending: [Topic] = []
    private(set) var staged: FeedPage?
    var page = 1
    var more = false
    var rss = false
    var refreshed: Date?
    var attempted: Date?

    func needsRefresh(now: Date = .now) -> Bool {
        if let attempted, now.timeIntervalSince(attempted) < 10 { return false }
        return refreshed.map { now.timeIntervalSince($0) >= 60 } ?? true
    }

    // A background response must not resize, reorder or remove any visible row.
    mutating func stage(_ result: FeedPage, now: Date = .now) {
        var known = Set(topics.map(\.id))
        pending = (result.topics + pending).filter { known.insert($0.id).inserted }
        staged = result
        refreshed = now
    }

    mutating func publishLatest() {
        guard let staged else { return }
        let previous = topics
        var known = Set<Int64>()
        topics = (staged.topics + pending + previous).filter { known.insert($0.id).inserted }
        if page == 1 { more = staged.more }
        rss = staged.rss
        pending = []
        self.staged = nil
    }

    mutating func accept(_ result: FeedPage, next: Int, now: Date = .now) {
        if next == 1 {
            stage(result, now: now)
            publishLatest()
        } else {
            var known = Set(topics.map(\.id))
            topics += result.topics.filter { known.insert($0.id).inserted }
            page = next
            more = result.more
            let loaded = Set(topics.map(\.id))
            pending.removeAll { loaded.contains($0.id) }
        }
        rss = result.rss
    }

}

/// Timestamps and pagination cursors belong to a query, but are not rendered.
/// Keep them current without invalidating List for a cache hit or a cancelled load.
@MainActor @Observable
final class FeedStore {
    // A refresh of populated rows should not invalidate the list for spinner changes.
    var busy = false
    @ObservationIgnored private var storage = FeedSnapshot()
    @ObservationIgnored private var cached: (terms: [String], hidden: Bool, value: FeedPresentation)?

    func presentation(mutedTerms: [String], hidePinned: Bool) -> FeedPresentation {
        access(keyPath: \.snapshot)
        if let cached, cached.terms == mutedTerms, cached.hidden == hidePinned { return cached.value }
        let value = FeedPresentation(topics: storage.topics, mutedTerms: mutedTerms, hidePinned: hidePinned)
        cached = (mutedTerms, hidePinned, value)
        return value
    }

    var snapshot: FeedSnapshot {
        get {
            access(keyPath: \.snapshot)
            return storage
        }
        set {
            if storage.more == newValue.more, storage.rss == newValue.rss,
               storage.pending == newValue.pending, storage.topics == newValue.topics {
                storage = newValue
            } else {
                withMutation(keyPath: \.snapshot) {
                    cached = nil
                    storage = newValue
                }
            }
        }
    }
}

struct FeedView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var board: Board
    var isActive = true
    var refreshRevision = 0
    let scrollPosition: FeedScrollPosition
    var onSelect: ((Topic) -> Void)?
    var linked = false
    @State private var store = FeedStore()
    private var snapshot: FeedSnapshot {
        get { store.snapshot }
        nonmutating set { store.snapshot = newValue }
    }
    @State private var retained: [FeedRequest: FeedSnapshot] = [:]
    @State private var displayedRequest: FeedRequest?
    private let sort: FeedSort = .replyTime
    private var busy: Bool {
        get { store.busy }
        nonmutating set { store.busy = newValue }
    }
    @State private var error: String?
    @State private var failedPage = 1
    @State private var requestID = UUID()
    @State private var visible = false
    @State private var activationTask: Task<Void, Never>?
    @State private var networkTask: Task<FeedPage, any Error>?
    @AppStorage("anode.hide-pinned") private var hidePinned = true

    private var request: FeedRequest { FeedRequest(board: board, sort: sort) }
    private var topics: [Topic] { snapshot.topics }
    private var more: Bool { snapshot.more }
    private var rss: Bool { snapshot.rss }
    private var allBoards: [Board] { workspace.availableBoards }
    private var visibleBoards: [Board] {
        [.all] + allBoards.filter { !workspace.hiddenBoards.contains($0.id) }
    }

    var body: some View {
        let presentation = store.presentation(mutedTerms: workspace.mutedTerms, hidePinned: hidePinned)
        let visibleTopics = presentation.topics
        let pinnedCount = presentation.pinnedCount
        let firstID = visibleTopics.first?.id
        VStack(spacing: 0) {
        BoardStrip(boards: visibleBoards, selection: $board)
        List {
            if let error {
                HStack(alignment: .top, spacing: Space.xs) {
                    Image(systemName: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90")
                    Text(error).font(AnodeFont.footnote).frame(maxWidth: .infinity, alignment: .leading)
                    Button("重试") { Task { await load(reset: failedPage == 1) } }.font(AnodeFont.footnote)
                }
                .foregroundStyle(Palette.secondaryText)
                    .listRowSeparator(.hidden)
            }
            if rss {
                Label("游客模式只显示公开订阅。登录后可浏览完整内容和阅读帖子。", systemImage: "person.crop.circle.badge.questionmark")
                    .font(AnodeFont.footnote)
                    .foregroundStyle(Palette.secondaryText)
                    .listRowSeparator(.hidden)
            }
            if pinnedCount > 0 {
                Button {
                    withAnimation(Motion.list(reduceMotion)) { hidePinned.toggle() }
                    Haptics.selection()
                } label: {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "pin.fill").foregroundStyle(Palette.pin)
                        Text("置顶帖 · \(pinnedCount)")
                        Spacer()
                        Text(hidePinned ? "已隐藏" : "已展开").foregroundStyle(Palette.secondaryText)
                        Image(systemName: hidePinned ? "chevron.down" : "chevron.up")
                    }
                    .font(AnodeFont.metadata)
                    .padding(.vertical, Space.xxs)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hidePinned ? "显示置顶帖" : "隐藏置顶帖")
                .accessibilityValue("\(pinnedCount) 条")
                .accessibilityIdentifier("feed.pinned-toggle")
            }
            ForEach(visibleTopics) { topic in
                // Keep the entire presentation out of each row's captured values.
                let isTail = presentation.paginationIDs.contains(topic.id)
                TopicListRow(topic: topic, onSelect: onSelect)
                    .background {
                        if topic.id == firstID {
                            FeedScrollInsets(position: scrollPosition).frame(width: 0, height: 0)
                        }
                    }
                    .onAppear {
                        if isTail { loadMoreIfNeeded() }
                    }
            }
            if topics.isEmpty && busy { LoadingState(title: "正在加载帖子").listRowSeparator(.hidden) }
            if visibleTopics.isEmpty && !busy {
                if error == nil {
                    EmptyState(title: pinnedCount > 0 && hidePinned ? "暂无普通帖子" : "暂无帖子", systemImage: "text.bubble",
                               message: more ? "可以加载更多帖子，或换一个频道。" : "下拉刷新，或检查频道与内容过滤设置。")
                        .listRowSeparator(.hidden)
                }
            }
            if more {
                FeedMoreButton(loading: store) { Task { await load(reset: false) } }
                    .font(AnodeFont.secondary)
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .contentMargins(.bottom, 96, for: .scrollContent)
        .toolbar(linked ? .visible : .hidden, for: .navigationBar)
        .navigationTitle(linked ? board.name : "")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load(reset: true) }
        .task(id: request) {
            selectRequest()
            await revalidate()
        }
        .onAppear { visible = true; scrollPosition.resume(); activate() }
        .onDisappear { visible = false; suspend() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            retained.removeAll()
        }
        .onChange(of: isActive) { _, active in
            if active { scrollPosition.resume(); activate() }
            else { suspend() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, visible, isActive { scrollPosition.resume(); activate() }
            else { suspend() }
        }
        .onChange(of: refreshRevision) { _, _ in
            showLatest()
        }
        .onChange(of: visibleBoards) { _, boards in
            if !linked && !boards.contains(board) { board = .all }
        }
        .overlay(alignment: .bottomTrailing) {
            if !snapshot.pending.isEmpty {
                Button("\(snapshot.pending.count) 条新帖子 · 点击查看") {
                    showLatest()
                }
                .font(AnodeFont.metadata)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("feed.new-topics")
                .padding(Space.page)
            }
        }
        }
    }

    private func showLatest() {
        activationTask?.cancel()
        interruptLoad()
        scrollPosition.scrollToTop(animated: !reduceMotion)
        schedulePublication()
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-fixture-feed") { return }
#endif
        Task { await load(reset: true) }
    }

    private func schedulePublication() {
        guard snapshot.staged != nil else { return }
        scrollPosition.whenSettledAtTop { [weak store] in
            store?.snapshot.publishLatest()
        }
    }

    private func loadMoreIfNeeded() {
        guard more, !busy, error == nil else { return }
        Task { await load(reset: false) }
    }

    private func suspend() {
        scrollPosition.suspend()
        activationTask?.cancel()
        interruptLoad()
    }

    private func interruptLoad() {
        guard busy else { return }
        networkTask?.cancel()
        networkTask = nil
        requestID = UUID()
        busy = false
        // Do this before retaining the old channel. A cancelled request should
        // not debounce a quick return to an empty feed for ten seconds.
        if failedPage == 1 { snapshot.attempted = nil }
    }

    private func selectRequest() {
        guard displayedRequest != request else { return }
        scrollPosition.reset()
        interruptLoad()
        let restored = retained.removeValue(forKey: request)
        if let displayedRequest { retained[displayedRequest] = snapshot }
        if retained.count > 16, let key = retained.keys.first(where: { $0 != displayedRequest && $0.board != .all }) {
            retained.removeValue(forKey: key)
        }
        snapshot = restored ?? FeedSnapshot(topics: board == .all && sort == .replyTime ? workspace.library.feed ?? [] : [])
        displayedRequest = request
        requestID = UUID()
        busy = false
        error = nil
    }

    private func activate() {
        guard visible, isActive, scenePhase == .active else { return }
        activationTask?.cancel()
        activationTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            schedulePublication()
            await revalidate()
        }
    }

    private func revalidate() async {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-fixture-feed") { return }
#endif
        guard isActive, scenePhase == .active, snapshot.needsRefresh(), !busy else { return }
        await load(reset: true, silent: !topics.isEmpty)
    }

    private func load(reset: Bool, silent: Bool = false) async {
        guard !Task.isCancelled, !busy, displayedRequest == request, reset || more else { return }
        let id = UUID()
        requestID = id
        let generation = workspace.generation
        let input = request
        let next = reset ? 1 : snapshot.page + 1
        failedPage = next
        let isHome = input.board == .all && input.sort == .replyTime
        if reset { snapshot.attempted = .now }
        busy = true
        if !silent { error = nil }
        defer { if requestID == id { busy = false; networkTask = nil } }
        do {
            let client = workspace.community
            let guest = workspace.account == nil
            let task = Task { try await client.feed(board: input.board, sort: input.sort, page: next, guest: guest) }
            networkTask = task
            let result = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled, !task.isCancelled else { throw CancellationError() }
            guard requestID == id, request == input, workspace.generation == generation else { return }
            var updated = snapshot
            if reset && !topics.isEmpty {
                updated.stage(result)
            } else {
                updated.accept(result, next: next)
            }
            // A network response must not animate every row while the user is dragging.
            // Explicit reveal/pin actions retain the existing list animation tokens.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { snapshot = updated }
            if reset { schedulePublication() }
            if isHome && reset { workspace.publishFeedCount(result.topics.count) }
            if !result.boards.isEmpty || isHome && reset {
                workspace.cacheFeed(isHome && reset ? result.topics : nil, boards: result.boards)
            }
        } catch is CancellationError {
            if requestID == id && reset { snapshot.attempted = nil }
        } catch {
            if (error as? URLError)?.code == .cancelled {
                if requestID == id && reset { snapshot.attempted = nil }
                return
            }
            if !Task.isCancelled, requestID == id, request == input, workspace.generation == generation {
                if !silent { self.error = error.localizedDescription }
            }
        }
    }
}

private struct FeedMoreButton: View {
    let loading: FeedStore
    let action: () -> Void

    var body: some View {
        Button("加载更多帖子", action: action).disabled(loading.busy)
    }
}

/// UIKit can adjust a retained List offset when a detail hides the floating tab bar.
/// Freeze before navigation, then restore after its transition, without rebuilding the feed.
@MainActor
final class FeedScrollPosition {
    private weak var scroll: UIScrollView?
    private var observation: NSKeyValueObservation?
    private var offset: CGPoint?
    private var active = true
    private var needsRestore = false
    private var resumeID = UUID()

    private var publish: (() -> Void)?
    private var settleTask: Task<Void, Never>?

    func scrollToTop(animated: Bool) {
        reset()
        guard let scroll else { return }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: -scroll.adjustedContentInset.top), animated: animated)
    }

    func whenSettledAtTop(_ action: @escaping () -> Void) {
        publish = action
        checkTop()
    }

    private func checkTop() {
        guard publish != nil, let scroll,
              scroll.contentOffset.y + scroll.adjustedContentInset.top <= 1 else { return }
        settleTask?.cancel()
        settleTask = Task { [weak self, weak scroll] in
            repeat {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                guard let self, let scroll, self.scroll === scroll,
                      scroll.contentOffset.y + scroll.adjustedContentInset.top <= 1 else { return }
                if self.active && !scroll.isTracking && !scroll.isDragging && !scroll.isDecelerating {
                    self.publish?()
                    self.publish = nil
                    return
                }
            } while !Task.isCancelled
        }
    }

    func attach(_ value: UIScrollView) {
        guard scroll !== value else { return }
        observation?.invalidate()
        scroll = value
        observation = value.observe(\.contentOffset, options: [.new]) { [weak self] scroll, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if scroll.isTracking || scroll.isDragging || scroll.isDecelerating {
                    if self.needsRestore { self.reset() }
                    self.offset = scroll.contentOffset
                }
                self.checkTop()
            }
        }
        checkTop()
        if needsRestore {
            DispatchQueue.main.async { [weak self] in self?.resume() }
        }
    }

    func reset() {
        offset = nil
        active = true
        needsRestore = false
        resumeID = UUID()
    }

    func suspend() {
        settleTask?.cancel()
        publish = nil
        if active, let scroll { offset = scroll.contentOffset }
        needsRestore = offset != nil
        active = false
        resumeID = UUID()
    }

    func resume() {
        guard needsRestore else { active = true; return }
        let stamp = UUID()
        resumeID = stamp
        guard offset != nil else { active = true; needsRestore = false; return }
        needsRestore = true
        guard let scroll else { active = false; return }
        active = false

        let restore: @MainActor @Sendable (Bool) -> Void = { [weak self, weak scroll] final in
            guard let self, let scroll, self.resumeID == stamp, self.scroll === scroll else { return }
            if !scroll.isTracking, !scroll.isDragging, !scroll.isDecelerating,
               let offset = self.offset, scroll.contentOffset != offset {
                UIView.performWithoutAnimation { scroll.setContentOffset(offset, animated: false) }
            }
            if final {
                self.needsRestore = false
                self.active = true
            }
        }

        var scheduledByTransition = false
        var responder: UIResponder? = scroll
        while let item = responder {
            if let controller = item as? UIViewController, let transition = controller.transitionCoordinator {
                if transition.animate(alongsideTransition: nil, completion: { _ in restore(false) }) {
                    scheduledByTransition = true
                    break
                }
            }
            responder = item.next
        }
        if !scheduledByTransition {
            DispatchQueue.main.async { restore(false) }
        }
        // TabView and NavigationSplitView can finish their layout after the
        // transition callback or the first main-queue turn. Reassert the
        // saved offset until the destination has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { restore(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { restore(true) }
    }
}

/// The feed owns its category header and bottom margin; automatic insets would count them twice.
private struct FeedScrollInsets: UIViewRepresentable {
    let position: FeedScrollPosition
    func makeUIView(context: Context) -> UIView { Probe(position: position) }
    func updateUIView(_ uiView: UIView, context: Context) { (uiView as? Probe)?.configure() }

    private final class Probe: UIView {
        let position: FeedScrollPosition
        init(position: FeedScrollPosition) { self.position = position; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.configure() }
        }

        func configure() {
            var ancestor = superview
            while let parent = ancestor {
                if let scroll = parent as? UIScrollView ?? parent.subviews.compactMap({ $0 as? UIScrollView }).first {
                    if scroll.contentInsetAdjustmentBehavior != .never { scroll.contentInsetAdjustmentBehavior = .never }
                    position.attach(scroll)
                    return
                }
                ancestor = parent.superview
            }
        }
    }
}

struct ChannelSettings: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    var boards: [Board]

    var body: some View {
        NavigationStack {
            List {
                ForEach(workspace.library.boards ?? boards) { board in
                    Toggle(board.name, isOn: Binding(
                        get: { !(workspace.library.hiddenBoards ?? []).contains(board.id) },
                        set: { shown in
                            workspace.updateLibrary {
                                var hidden = $0.hiddenBoards ?? []
                                if shown { hidden.remove(board.id) } else { hidden.insert(board.id) }
                                $0.hiddenBoards = hidden
                            }
                        }
                    ))
                }
                .onMove { from, to in
                    workspace.updateLibrary {
                        var order = $0.boards ?? boards
                        order.move(fromOffsets: from, toOffset: to)
                        $0.boards = order
                    }
                }
            }
            .navigationTitle("频道管理")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }
}
