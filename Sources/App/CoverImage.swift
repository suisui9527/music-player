import SwiftUI
import UIKit

/// 封面缓存：切歌时旧图保留到新图下载成功，再交叉淡入，
/// 避免 AsyncImage 先闪占位图、再弹出新封面的画面跳动。
final class CoverImageCache {
    static let shared = CoverImageCache()
    private let cache = NSCache<NSString, UIImage>()

    func image(for url: URL) async -> UIImage? {
        // 封面只请求 https 公网地址，http 自动升级；本机/局域网直接拒绝（J1）
        guard let url = NetworkGuard.validatedCoverURL(url.absoluteString) else { return nil }
        let key = url.absoluteString as NSString
        if let cached = cache.object(forKey: key) { return cached }
        // 专属会话逐跳校验重定向，防封面地址跳回内网（J1）
        let session = URLSession(configuration: .ephemeral,
                                 delegate: PublicHTTPSRedirectDelegate(),
                                 delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, _) = try? await session.data(from: url),
              let image = UIImage(data: data) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// 带缓存与交叉淡入的封面图。占位图只在从未加载成功时出现；
/// 切歌期间一直显示上一张封面，新图就绪后 0.35s 淡入替换。
struct CachedCover<Placeholder: View>: View {
    let cover: String?
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: UIImage?
    @State private var imageKey: String?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .id(imageKey)
                    .transition(.opacity)
            } else {
                placeholder()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(.easeInOut(duration: 0.35), value: imageKey)
        .task(id: cover) { await load() }
    }

    private func load() async {
        // 新曲无图/坏图：清掉旧封面显示本曲占位，不残留上一首的图
        guard let cover, let url = URL(string: cover) else {
            image = nil; imageKey = nil; return
        }
        if imageKey == cover { return }
        guard let loaded = await CoverImageCache.shared.image(for: url) else {
            if imageKey != cover { image = nil; imageKey = nil }
            return
        }
        if Task.isCancelled { return }
        image = loaded
        imageKey = cover
    }
}
