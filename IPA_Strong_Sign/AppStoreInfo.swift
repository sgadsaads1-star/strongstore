import Foundation
import SwiftUI

/// معلومات التطبيق الأصلي من App Store (صور المعاينة، التقييم، العمر) عبر iTunes Lookup العام.
struct StoreInfo: Codable, Hashable {
    var screenshots: [URL]
    var ipadScreenshots: [URL]
    var rating: Double?
    var ratingCount: Int?
    var age: String?
    var seller: String?
    var genre: String?
    /// صفحة التطبيق بموقع App Store (منها ناخذ فيديو المعاينة)
    var pageURL: URL? = nil
}

/// يجيب المعلومات حسب Bundle ID، مع كاش بالذاكرة وعلى القرص
actor StoreLookup {
    static let shared = StoreLookup()
    private var memory: [String: StoreInfo?] = [:]
    private var inflight: [String: Task<StoreInfo?, Never>] = [:]
    private let cacheDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("StoreInfo2", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// النسخ المعدّلة أحياناً تضيف لاحقة للمعرّف (com.spotify.client.ios.xxx) → نجرّب الأقصر
    static func candidates(_ bundle: String) -> [String] {
        let parts = bundle.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return [] }
        var out: [String] = []
        var n = parts.count
        while n >= 2 && out.count < 3 { out.append(parts.prefix(n).joined(separator: ".")); n -= 1 }
        return out
    }

    func info(bundleID: String) async -> StoreInfo? {
        guard !bundleID.isEmpty else { return nil }
        if let m = memory[bundleID] { return m }
        if let t = inflight[bundleID] { return await t.value }
        let file = cacheDir.appendingPathComponent(bundleID.replacingOccurrences(of: "/", with: "_") + ".json")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: file.path), let date = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(date) < 7 * 86400, let data = try? Data(contentsOf: file) {
            let cached = try? JSONDecoder().decode(StoreInfo?.self, from: data)
            if let cached { memory[bundleID] = cached; return cached }
        }
        let task = Task<StoreInfo?, Never> {
            for c in Self.candidates(bundleID) {
                for country in ["us", "sa"] {
                    if let r = await Self.fetch(bundle: c, country: country) { return r }
                }
            }
            return nil
        }
        inflight[bundleID] = task
        let result = await task.value
        inflight[bundleID] = nil
        memory[bundleID] = result
        if result != nil, let data = try? JSONEncoder().encode(result) { try? data.write(to: file, options: .atomic) }
        return result
    }

    private static func fetch(bundle: String, country: String) async -> StoreInfo? {
        var c = URLComponents(string: "https://itunes.apple.com/lookup")!
        c.queryItems = [.init(name: "bundleId", value: bundle), .init(name: "country", value: country), .init(name: "entity", value: "software")]
        guard let url = c.url, let (data, _) = try? await URLSession.shared.data(from: url),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let r = (j["results"] as? [[String: Any]])?.first else { return nil }
        let shots = ((r["screenshotUrls"] as? [String]) ?? []).compactMap(URL.init(string:))
        let pad = ((r["ipadScreenshotUrls"] as? [String]) ?? []).compactMap(URL.init(string:))
        return StoreInfo(screenshots: shots, ipadScreenshots: pad,
                         rating: r["averageUserRating"] as? Double, ratingCount: r["userRatingCount"] as? Int,
                         age: r["trackContentRating"] as? String ?? r["contentAdvisoryRating"] as? String,
                         seller: r["sellerName"] as? String, genre: r["primaryGenreName"] as? String,
                         pageURL: (r["trackViewUrl"] as? String).flatMap { URL(string: $0.components(separatedBy: "?")[0]) })
    }
}

/// قسم "المعاينة" مثل App Store: الصور كبيرة وبشكلها الحقيقي (الطولية طويلة، والعرضية بعرض الشاشة)،
/// تنسحب صورة صورة، والضغط يفتحها بالشاشة الكاملة.
struct PreviewShots: View {
    let shots: [URL]
    /// لجلب فيديو المعاينة (أول خانة بالصف، مثل App Store)
    var bundleID = ""
    @State private var video: URL?
    @State private var videoReady = false
    @State private var open: URL?
    /// العرض ÷ الطول. من الرابط إذا معروف (صور أبل: 392x696bb.jpg)، وإلا من أول صورة تنحمّل
    @State private var measured: CGFloat?

    private var aspect: CGFloat { measured ?? shots.first.flatMap(Self.aspect(of:)) ?? 0.5 }

    var body: some View {
        // الحاوية تبقى حتى لو فاضية، حتى البحث عن الفيديو يشتغل حتى بدون صور
        VStack(spacing: 0) { content }
            .task(id: bundleID) {
                if !bundleID.isEmpty { video = await VideoLookup.shared.video(bundleID: bundleID) }
            }
    }

    @ViewBuilder private var content: some View {
        if !shots.isEmpty || video != nil {
            let screen = UIScreen.main.bounds.width
            let landscape = aspect > 1
            // العرضية: عرض الشاشة ناقص طرف حتى الجاية تبين. الطولية: طويلة مثل App Store
            let w = landscape ? screen - 56 : min(screen * 0.64, 300)
            let h = landscape ? w / aspect : min(w / aspect, 600)
            let width = landscape ? w : h * aspect
            VStack(alignment: .leading, spacing: 12) {
                Text("المعاينة").font(Theme.display(22)).padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        if let video {
                            LoopingVideo(url: video) { withAnimation(.easeInOut(duration: 0.6)) { videoReady = true } }
                                .frame(width: shots.isEmpty ? screen - 56 : width, height: shots.isEmpty ? (screen - 56) * 9 / 16 : h)
                                .background(Theme.paper2)
                                .overlay { if !videoReady { ProgressView() } }
                                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Theme.line, lineWidth: 1))
                                .shadow(color: .black.opacity(0.22), radius: 10, y: 6)
                        }
                        ForEach(shots, id: \.self) { u in
                            Button { open = u } label: { tile(u, width: width, height: h) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 14) // مكان الظل
                    .modifier(PagingTargets())
                }
                .modifier(PagingBehavior())
            }
            .task(id: shots.first) {
                guard let first = shots.first, Self.aspect(of: first) == nil, measured == nil,
                      let img = await ImageCache.shared.image(first, px: 300), img.size.height > 0 else { return }
                withAnimation(.easeOut(duration: 0.2)) { measured = img.size.width / img.size.height }
            }
            .fullScreenCover(item: $open) { u in
                ZStack(alignment: .topTrailing) {
                    Color.black.ignoresSafeArea()
                    TabView(selection: Binding(get: { u }, set: { open = $0 })) {
                        ForEach(shots, id: \.self) { s in
                            CachedImage(url: ScreenshotURL.large(s, points: 1000), points: 1000, contentMode: .fit) {
                                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .padding(.horizontal, 16)
                            .tag(s)
                        }
                    }
                    .tabViewStyle(.page)
                    Button { open = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 38, height: 38).background(.white.opacity(0.18), in: Circle())
                    }
                    .padding(18)
                }
            }
        }
    }

    private func tile(_ u: URL, width: CGFloat, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return CachedImage(url: ScreenshotURL.large(u, points: max(width, height)), points: max(width, height)) {
            ZStack { Theme.paper2; ProgressView() }
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay(shape.stroke(Theme.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 10, y: 6)
    }

    /// صور أبل يكون بالرابط حجمها: .../392x696bb.jpg → 392/696
    static func aspect(of u: URL) -> CGFloat? {
        let name = u.lastPathComponent
        guard let r = name.range(of: "^\\d+x\\d+", options: .regularExpression) else { return nil }
        let parts = name[r].split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
        return CGFloat(parts[0] / parts[1])
    }
}

extension URL: Identifiable { public var id: String { absoluteString } }

/// هوية المتجر/الموزّع (تظهر بصفحة كل تطبيق وبالإعدادات)
enum Owner {
    static let store = "StrongStore"
    static let handle = "@yk5y5"
    static let telegram = URL(string: "https://t.me/yk5y5")!
    static let channel = URL(string: "https://t.me/ipastrong")!
}

/// شارة المتجر: صورتك + الاسم + حساب التيليگرام
struct OwnerBadge: View {
    var size: CGFloat = 22
    var body: some View {
        Link(destination: Owner.telegram) {
            HStack(spacing: 6) {
                Image("Owner").resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
                Text("\(Owner.store) · \(Owner.handle)").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.accent).lineLimit(1)
            }
        }
    }
}
