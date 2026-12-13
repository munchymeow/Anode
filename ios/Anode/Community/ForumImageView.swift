import SwiftUI

/// Full-screen viewer. Swipe sideways between the images of a post, pinch or double-tap to zoom.
struct ForumImageView: View {
    @Environment(\.dismiss) private var dismiss
    let urls: [URL]
    @State private var index: Int

    init(urls: [URL], start: URL) {
        self.urls = urls.isEmpty ? [start] : urls
        _index = State(initialValue: urls.firstIndex(of: start) ?? 0)
    }

    private var selection: URL? { urls.indices.contains(index) ? urls[index] : nil }

    var body: some View {
        NavigationStack {
            TabView(selection: $index) {
                ForEach(urls.indices, id: \.self) { position in
                    ZoomableImage(url: urls[position]).tag(position)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(Color.black)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(urls.count > 1 ? "\(index + 1) / \(urls.count)" : "图片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { if let selection { ShareLink(item: selection) } }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct ZoomableImage: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let url: URL
    @State private var image: UIImage?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        ZStack {
            if let image {
                ImageZoomSurface(image: image, reducedMotion: reduceMotion)
            } else if failed {
                    VStack(spacing: Space.s) {
                        Image(systemName: "photo.badge.exclamationmark").font(.largeTitle)
                        Text("无法加载图片")
                        Button("重试图片") { retry += 1 }
                        Link("在浏览器打开", destination: url)
                    }
                    .foregroundStyle(.white.opacity(0.8))
            } else { ProgressView().tint(.white) }
        }
        .task(id: retry) {
            failed = false
            let loader = workspace.images
            if retry > 0 { await loader.forgetFailure(url, maxPixel: 2600) }
            do {
                let result = try await loader.image(url, maxPixel: 2600)
                guard !Task.isCancelled else { return }
                image = result
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

/// Native pinch inertia, double-tap zoom and two-axis panning; the gallery owns swipes at 1×.
struct ImageZoomSurface: UIViewRepresentable {
    let image: UIImage
    let reducedMotion: Bool
    func makeUIView(context: Context) -> ZoomScrollView { ZoomScrollView() }
    func updateUIView(_ view: ZoomScrollView, context: Context) {
        view.reducedMotion = reducedMotion
        view.display(reducedMotion ? image.images?.first ?? image : image)
    }
}

final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
    let picture = UIImageView()
    var reducedMotion = false
    private var previousSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 6
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        picture.contentMode = .scaleAspectFit
        picture.isAccessibilityElement = true
        picture.accessibilityLabel = "帖子图片，双击缩放"
        addSubview(picture)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
        panGestureRecognizer.isEnabled = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func display(_ image: UIImage) {
        guard picture.image !== image else { return }
        picture.image = image
        previousSize = .zero
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if previousSize != bounds.size, bounds.width > 0, bounds.height > 0, let image = picture.image {
            previousSize = bounds.size
            setZoomScale(1, animated: false)
            let ratio = min(bounds.width / image.size.width, bounds.height / image.size.height)
            picture.frame = CGRect(origin: .zero, size: CGSize(width: image.size.width * ratio, height: image.size.height * ratio))
            contentSize = picture.bounds.size
        }
        centerPicture()
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        panGestureRecognizer.isEnabled = zoomScale > 1.01
        centerPicture()
    }
    private func centerPicture() {
        picture.center = CGPoint(x: max(contentSize.width, bounds.width) / 2, y: max(contentSize.height, bounds.height) / 2)
        picture.accessibilityValue = "\(Int(zoomScale * 100))%"
    }
    @objc func toggleZoom() { setZoomScale(zoomScale > 1.01 ? 1 : 2.5, animated: !reducedMotion) }
}
