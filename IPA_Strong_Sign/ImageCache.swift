import UIKit
import SwiftUI
import ImageIO
import CryptoKit

/// تحميل صور سريع: يصغّر الصورة لحجم العرض (بدل فك أيقونة 1024px لكل خلية)،
/// ويخزّنها بالذاكرة وعلى القرص، وما يحمّل نفس الصورة مرتين بنفس الوقت.
final class ImageCache {
    static let shared = ImageCache()

    private let memory = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let dir: URL
    private let session: URLSession

    private init() {
        memory.countLimit = 600
        memory.totalCostLimit = 80 << 20
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let c = URLSessionConfiguration.default
        c.httpMaximumConnectionsPerHost = 8
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.urlCache = URLCache.shared
        c.timeoutIntervalForRequest = 30
        session = URLSession(configuration: c)
    }

    private func key(_ url: URL, _ px: Int) -> String { "\(px)|\(url.absoluteString)" }

    /// من الذاكرة فوراً (بدون انتظار) — حتى الخلية تبين بدون وميض لما ترجع لها
    func cached(_ url: URL, px: Int) -> UIImage? { memory.object(forKey: key(url, px) as NSString) }

    func image(_ url: URL, px: Int) async -> UIImage? {
        let k = key(url, px)
        if let m = memory.object(forKey: k as NSString) { return m }
        lock.lock()
        if let t = inflight[k] { lock.unlock(); return await t.value }
        let t = Task.detached(priority: .userInitiated) { [self] () -> UIImage? in
            let file = dir.appendingPathComponent(Self.hash(k) + ".jpg")
            // 1) من القرص (مصغّرة جاهزة)
            if let d = try? Data(contentsOf: file), let img = UIImage(data: d) { return img }
            // 2) من الإنترنت (أو URLCache) ونصغّرها
            guard let (data, resp) = try? await session.data(from: url),
                  ((resp as? HTTPURLResponse)?.statusCode ?? 200) < 400,
                  let img = Self.downsample(data, maxPixel: px) else { return nil }
            if let jpg = img.jpegData(compressionQuality: 0.85) { try? jpg.write(to: file, options: .atomic) }
            return img
        }
        inflight[k] = t
        lock.unlock()
        let img = await t.value
        lock.lock(); inflight[k] = nil; lock.unlock()
        if let img { memory.setObject(img, forKey: k as NSString, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4)) }
        return img
    }

    /// ImageIO: يفك الصورة مباشرة بالحجم المطلوب (أسرع وأقل ذاكرة من فك الصورة كاملة)
    static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, opts) else { return nil }
        let thumb = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(16, maxPixel),
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumb) else { return nil }
        return UIImage(cgImage: cg)
    }

    private static func hash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// صورة من رابط عبر ImageCache — بديل AsyncImage (اللي يعيد التحميل والفك كل مرة)
struct CachedImage<Placeholder: View>: View {
    let url: URL?
    /// أكبر ضلع بالنقاط (يتحوّل لبكسلات حسب الشاشة)
    let points: CGFloat
    var contentMode: ContentMode = .fill
    @ViewBuilder var placeholder: () -> Placeholder
    /// الصورة مع رابطها: إذا الخلية انعاد استخدامها لتطبيق ثاني ما تبقى صورة القديم
    @State private var loaded: (url: URL, image: UIImage)?

    private var px: Int { Int(points * UIScreen.main.scale) }

    var body: some View {
        let mine = (loaded?.url == url) ? loaded?.image : nil
        let img = mine ?? url.flatMap { ImageCache.shared.cached($0, px: px) }
        Group {
            if let img { Image(uiImage: img).resizable().aspectRatio(contentMode: contentMode) }
            else { placeholder() }
        }
        .task(id: url) {
            guard let url, img == nil else { return }
            if let i = await ImageCache.shared.image(url, px: px), !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.15)) { loaded = (url, i) }
            }
        }
    }
}
