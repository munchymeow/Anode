import SwiftUI
import WidgetKit

private struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

private struct SnapshotTimeline: TimelineProvider {
    let kind: String

    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(Date(timeIntervalSinceNow: 1_800))))
    }

    private func entry() -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: WidgetSnapshot.read(kind))
    }
}

private struct SnapshotTile: View {
    let entry: SnapshotEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("每日脉搏", systemImage: "waveform.path").font(.subheadline.weight(.semibold))
            Spacer()
            if let snapshot = entry.snapshot {
                Text("\(snapshot.count)").font(.title2.monospacedDigit().bold()).privacySensitive()
                Text("最近加载的帖子").font(.caption)
                Text(snapshot.updated, style: .relative).font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("打开 Anode 刷新首页").font(.footnote)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "anode://community"))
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

@main
struct AnodeWidgetBundle: WidgetBundle {
    var body: some Widget { PulseWidget() }
}
