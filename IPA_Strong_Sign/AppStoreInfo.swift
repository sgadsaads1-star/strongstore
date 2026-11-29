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
}

/// يجيب المعلومات حسب Bundle ID، مع كاش بالذاكرة وعلى القرص
actor StoreLookup {
    static let shared = StoreLookup()
    private var memory: [String: StoreInfo?] = [:]
    private var inflight: [String: Task<StoreInfo?, Never>] = [:]
    private let cacheDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("StoreInfo", isDirectory: true)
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
                         seller: r["sellerName"] as? String, genre: r["primaryGenreName"] as? String)
    }
}

/// قسم "المعاينة": صور App Store قابلة للسحب، والضغط يفتحها بالشاشة الكاملة
struct PreviewShots: View {
    let shots: [URL]
    @State private var open: URL?

    var body: some View {
        if !shots.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("المعاينة").font(Theme.display(22)).padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(shots, id: \.self) { u in
                            Button { open = u } label: { shot(u).frame(width: 230, height: 460) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .fullScreenCover(item: $open) { u in
                ZStack(alignment: .topTrailing) {
                    Color.black.ignoresSafeArea()
                    TabView(selection: Binding(get: { u }, set: { open = $0 })) {
                        ForEach(shots, id: \.self) { s in
                            shot(s, fit: true).padding(.horizontal, 16).tag(s)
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

    private func shot(_ u: URL, fit: Bool = false) -> some View {
        AsyncImage(url: u) { phase in
            switch phase {
            case .success(let img): img.resizable().aspectRatio(contentMode: .fit)
            case .failure: Image(systemName: "photo").font(.system(size: 30)).foregroundStyle(Theme.ink3).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.paper2)
            default: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.paper2)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: fit ? 24 : 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: fit ? 24 : 22, style: .continuous).stroke(Theme.line, lineWidth: fit ? 0 : 1))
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
