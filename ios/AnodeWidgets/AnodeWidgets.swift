import SwiftUI
import WidgetKit

private struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let servers: Bool
}

private struct SnapshotTimeline: TimelineProvider {
    let kind: String

    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: nil, servers: kind == WidgetSnapshot.serversKind)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(Date(timeIntervalSinceNow: 1_800))))
    }

    private func entry() -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: WidgetSnapshot.read(kind), servers: kind == WidgetSnapshot.serversKind)
    }
}

private struct SnapshotTile: View {
    let entry: SnapshotEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(entry.servers ? "服务器" : "每日脉搏", systemImage: entry.servers ? "server.rack" : "waveform.path")
                .font(.subheadline.weight(.semibold))
            Spacer()
            if let snapshot = entry.snapshot {
                if entry.servers {
                    Text(snapshot.online.map { "\($0) / \(snapshot.count)" } ?? "\(snapshot.count)")
                        .font(.title2.monospacedDigit().bold()).privacySensitive()
                    Text(snapshot.online == nil ? "节点数" : "已知在线节点 / 节点").font(.caption)
                } else {
                    Text("\(snapshot.count)").font(.title2.monospacedDigit().bold()).privacySensitive()
                    Text("最近加载的帖子").font(.caption)
                }
                Text(snapshot.updated, style: .relative).font(.caption2).foregroundStyle(.secondary)
            } else {
                Text(entry.servers ? "打开 Anode 查看探针" : "打开 Anode 刷新首页").font(.footnote)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: entry.servers ? "anode://tools" : "anode://community"))
    }
}

struct PulseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.forumKind, provider: SnapshotTimeline(kind: WidgetSnapshot.forumKind)) {
            SnapshotTile(entry: $0)
        }
        .configurationDisplayName("Anode 每日脉搏")
        .description("查看最近加载的社区帖子数量。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct ServersWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.serversKind, provider: SnapshotTimeline(kind: WidgetSnapshot.serversKind)) {
            SnapshotTile(entry: $0)
        }
        .configurationDisplayName("Anode 服务器状态")
        .description("查看上次刷新的探针状态。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct AnodeWidgetBundle: WidgetBundle {
    var body: some Widget { PulseWidget(); ServersWidget() }
}
