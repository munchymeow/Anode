import AVFoundation
import SwiftUI

enum MarkdownLiteralAttribute: AttributedStringKey {
    typealias Value = Bool
    static let name = "anode.markdown.literal"
}

/// Verified against the site's Markdown editor and Android NodeSeekStickerCatalog.
struct ForumSticker: Hashable, Identifiable, Sendable {
    let group: String
    let stem: String
    let ext: String
    var id: String { group + stem }
    var token: String { ":\(id):" }
    var preview: URL { ForumURL.home.appending(path: "static/image/sticker/\(group)/\(stem).\(ext)") }
    var motion: URL? { group == "emoji" ? preview.deletingPathExtension().appendingPathExtension("mov") : nil }
    static let groups = [("xhj", "小黄鸡"), ("ac", "AC娘"), ("yct", "洋葱头"), ("emoji", "Fluent")]
    static let catalog: [Self] = {
        let gifs: Set<Int> = [4,8,9,10,12,13,14,15,16,17,18,19,20,21,23,26,27,28,29,30]
        var result = (1...32).map { Self(group: "xhj", stem: String(format: "%03d", $0), ext: gifs.contains($0) ? "gif" : "png") }
        for n in Array(1...54) + Array(1001...1040) + Array(2001...2055) {
            result.append(Self(group: "ac", stem: String(format: "%02d", n), ext: "png"))
        }
        result += (1...22).map { Self(group: "yct", stem: String(format: "%03d", $0), ext: "gif") }
        result += (0...48).map { Self(group: "emoji", stem: String(format: "%02d", $0), ext: "png") }
        return result
    }()
    static let lookup = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })
    static func asset(_ url: URL) -> Self? {
        guard ForumURL.allowedOrigin(url, host: "www.nodeseek.com") else { return nil }
        let parts = url.pathComponents
        guard parts.count == 6, parts[1...3] == ["static", "image", "sticker"],
              let item = lookup[parts[4].lowercased() + url.deletingPathExtension().lastPathComponent.lowercased()],
              item.group == parts[4].lowercased(), [item.ext, "mov", "webm"].contains(url.pathExtension.lowercased()) else { return nil }
        return item
    }

    /// Only invoked for a catalog MOV downloaded through ForumTransport. AVFoundation gets a local file.
    static func decodeMovie(_ data: Data) async throws -> UIImage {
        guard data.count <= 3_000_000, data.dropFirst(4).prefix(4) == Data("ftyp".utf8) else { throw ForumError.invalidResponse }
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".mov")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let seconds = try await asset.load(.duration).seconds
        guard seconds > 0, seconds <= 10 else { throw ForumError.invalidResponse }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 96, height: 96)
        generator.requestedTimeToleranceAfter = .zero
        generator.requestedTimeToleranceBefore = .zero
        let count = min(36, max(2, Int(seconds * 12)))
        var frames = [UIImage]()
        for i in 0..<count {
            try Task.checkCancellation()
            let time = CMTime(seconds: seconds * Double(i) / Double(count), preferredTimescale: 600)
            let result = try await generator.image(at: time)
            frames.append(UIImage(cgImage: result.image))
        }
        guard let image = UIImage.animatedImage(with: frames, duration: seconds) else { throw ForumError.invalidResponse }
        return image
    }

    enum Piece {
        case text(AttributedString)
        case sticker(ForumSticker, AttributedString)
    }

    private static let pattern = try! NSRegularExpression(pattern: #":([a-zA-Z]{2,5}\d{2,4}):"#)
    static func containsToken(_ text: String) -> Bool {
        guard text.contains(":") else { return false }
        return pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
    static func pieces(_ value: AttributedString) -> [Piece] {
        let plain = String(value.characters)
        var start = value.startIndex
        var result: [Piece] = []
        var count = 0
        for match in pattern.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            if count == 128 { break }
            guard let id = Range(match.range(at: 1), in: plain), let sticker = lookup[plain[id].lowercased()],
                  let span = Range(match.range, in: plain),
                  let lower = AttributedString.Index(span.lowerBound, within: value),
                  let upper = AttributedString.Index(span.upperBound, within: value),
                  value[lower..<upper].runs.allSatisfy({ $0.link == nil && $0.inlinePresentationIntent?.contains(.code) != true && $0[MarkdownLiteralAttribute.self] != true })
            else { continue }
            if start < lower { result.append(.text(AttributedString(value[start..<lower]))) }
            result.append(.sticker(sticker, AttributedString(value[lower..<upper])))
            count += 1
            start = upper
        }
        if start < value.endIndex { result.append(.text(AttributedString(value[start...]))) }
        return result
    }
}

/// Leave ordinary text on SwiftUI's fast path. Inline Text interpolation keeps link runs and wrapping.
struct ForumText: View {
    private let plain: String?
    private let attributed: AttributedString?
    init(_ string: String) { plain = string; attributed = nil }
    init(_ attributed: AttributedString) { plain = nil; self.attributed = attributed }
    var body: some View {
        if let plain, !ForumSticker.containsToken(plain) {
            Text(verbatim: plain)
        } else {
            formatted(attributed ?? AttributedString(plain ?? ""))
        }
    }

    @ViewBuilder private func formatted(_ value: AttributedString) -> some View {
        if value.characters.contains(":"), value.characters.lazy.filter({ $0 == ":" }).prefix(2).count == 2 {
            let pieces = ForumSticker.pieces(value)
            let stickers = pieces.compactMap { if case .sticker(let item, _) = $0 { item } else { nil as ForumSticker? } }
            if stickers.isEmpty { Text(value) }
            else { StickerLine(pieces: pieces, stickers: stickers) }
        } else { Text(value) }
    }
}

private struct StickerLine: View {
    let pieces: [ForumSticker.Piece]
    let stickers: [ForumSticker]
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @ScaledMetric private var edge: CGFloat = 23
    @State private var images = [ForumSticker: UIImage]()
    @State private var visible = false
    @State private var failed = Set<ForumSticker>()

    var body: some View {
        Group {
            if !reduceMotion && visible && phase == .active && images.values.contains(where: { $0.images != nil }) {
                TimelineView(.periodic(from: .now, by: 1 / 12)) { render(at: $0.date.timeIntervalSinceReferenceDate) }
            } else { render(at: 0) }
        }
        .accessibilityLabel(pieces.reduce("") { text, piece in
            switch piece {
            case .text(let value), .sticker(_, let value): return text + String(value.characters)
            }
        })
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: Request(items: stickers, reduced: reduceMotion)) {
            let loader = workspace.images
            let reduced = reduceMotion
            failed = []
            var seen = Set<ForumSticker>()
            var cached = [ForumSticker: UIImage]()
            let unique = stickers.filter { sticker in
                guard seen.insert(sticker).inserted else { return false }
                let url = reduced ? sticker.preview : (sticker.motion ?? sticker.preview)
                if let hit = loader.cached(url, maxPixel: 96) {
                    cached[sticker] = hit
                    return false
                }
                return true
            }
            images = cached
            for batch in stride(from: 0, to: unique.count, by: 4) {
                guard !Task.isCancelled else { return }
                await withTaskGroup(of: (ForumSticker, UIImage?).self) { group in
                    for sticker in unique.dropFirst(batch).prefix(4) {
                        group.addTask {
                            if !reduced, let mov = sticker.motion, let image = try? await loader.image(mov, maxPixel: 96) {
                                return (sticker, image)
                            }
                            guard !Task.isCancelled else { return (sticker, nil) }
                            return (sticker, try? await loader.image(sticker.preview, maxPixel: 96))
                        }
                    }
                    for await (item, image) in group where !Task.isCancelled {
                        if let image { images[item] = image }
                        else { failed.insert(item) }
                    }
                }
            }
        }
    }
    private struct Request: Equatable { let items: [ForumSticker]; let reduced: Bool }
    private func render(at time: TimeInterval) -> Text {
        pieces.reduce(Text("")) { line, piece in
            switch piece {
            case .text(let value): return Text("\(line)\(Text(value))")
            case .sticker(let item, let raw):
                guard let image = images[item] else {
                    if failed.contains(item) { return Text("\(line)\(Text(raw))") }
                    return Text("\(line)\(Text(Image(systemName: "face.smiling")).foregroundColor(.secondary))")
                }
                let frame: UIImage
                if let frames = image.images, !frames.isEmpty, image.duration > 0 {
                    frame = frames[Int(time / image.duration * Double(frames.count)) % frames.count]
                } else { frame = image }
                guard let cg = frame.cgImage else { return Text("\(line)\(Text(raw))") }
                let scale = CGFloat(max(cg.width, cg.height)) / edge
                let icon = Image(decorative: cg, scale: scale, orientation: .up)
                let token = Text(icon).baselineOffset(-edge * 0.18)
                return Text("\(line)\(token)")
            }
        }
    }
}

struct StickerPicker: View {
    @AppStorage("anode.recent-stickers") private var recent = ""
    @State private var group = "xhj"
    let insert: (String) -> Void
    private var history: [ForumSticker] { recent.split(separator: ",").compactMap { ForumSticker.lookup[String($0)] } }
    var body: some View {
        VStack(spacing: Space.s) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach((history.isEmpty ? [] : [("recent", "最近")]) + ForumSticker.groups, id: \.0) { key, label in
                        ChoiceChip(title: label, selected: group == key) { group = key }
                    }
                }.padding(.horizontal)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 54))]) {
                    ForEach(group == "recent" ? history : ForumSticker.catalog.filter { $0.group == group }) { item in
                        Button {
                            recent = ([item] + history.filter { $0 != item }).prefix(24).map(\.id).joined(separator: ",")
                            insert(item.token)
                        } label: {
                            RemoteImage(url: item.preview, maxPixel: 96, offersRetry: false) {
                                ProgressView()
                            } failure: { Text(item.id).font(.caption2) }
                            .scaledToFit().frame(width: 48, height: 48).padding(4).contentShape(Rectangle())
                        }
                        .accessibilityLabel(item.token).accessibilityIdentifier("sticker.\(item.id)")
                    }
                }.padding(.horizontal)
            }
        }
        .padding(.top, Space.l)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
