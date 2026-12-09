import SwiftUI

// تصميم المتجر بأسلوب App Store (بطاقات كبيرة متحركة، شرائط تنسحب، أقسام ملوّنة)
// بهوية StrongStore. كله واجهة بس: التنزيل والتوقيع يمرّون من نفس GetButton.

// MARK: - صور متحركة بدل الفيديو

/// فيديو المعاينة الأصلي من App Store إذا موجود (صامت ويعيد نفسه)، وإذا ما موجود:
/// صور التطبيق تتحرك (تكبر وتنزلق يمين ويسار) وتتبدّل وحدة ورا الثانية مثل الفيديو.
/// إذا ما إله صور: أيقونته الكبيرة فوق خلفية ضبابية من ألوانها.
struct MotionMedia: View {
    let app: CatalogApp
    /// false بالأماكن الصغيرة الكثيرة (حتى ما تشتغل فيديوهات هواية مرة وحدة)
    var video = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shots: [URL] = []
    @State private var index = 0
    @State private var zoom = false
    @State private var videoURL: URL?
    @State private var videoReady = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                BlurredIcon(url: app.iconURL)
                if shots.isEmpty {
                    AppIcon(url: app.iconURL, size: min(geo.size.width, geo.size.height) * 0.42)
                        .rotationEffect(.degrees(zoom ? -4 : -10))
                        .shadow(color: .black.opacity(0.35), radius: 26, y: 16)
                        .scaleEffect(zoom ? 1.08 : 0.96)
                        .offset(y: -geo.size.height * 0.08)
                } else {
                    ForEach(Array(shots.enumerated()), id: \.element) { i, u in
                        if i == index {
                            // الصورة تكبر وتنزلق: نحتاج دقة أعلى من حجم البطاقة
                            let side = max(geo.size.width, geo.size.height) * 2.4
                            let dir: CGFloat = i % 2 == 0 ? 1 : -1
                            CachedImage(url: ScreenshotURL.large(u, points: side), points: side) { Color.clear }
                                .frame(width: geo.size.width, height: geo.size.height)
                                .scaleEffect(zoom ? 1.22 : 1.04, anchor: i % 2 == 0 ? .top : .center)
                                .offset(x: (zoom ? 1 : -1) * dir * geo.size.width * 0.05,
                                        y: (zoom ? -1 : 1) * geo.size.height * 0.02)
                                .clipped()
                                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 1.08)),
                                                        removal: .opacity))
                        }
                    }
                }
                if let videoURL {
                    LoopingVideo(url: videoURL) { withAnimation(.easeInOut(duration: 0.35)) { videoReady = true } }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .opacity(videoReady ? 1 : 0)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            // الصورة تكبر بالحركة وتطلع برة حدودها: القص يخفيها بس اللمس يبقى، فنطفي اللمس عليها
            // (جان يغطي جرس الإشعارات ويفتح التطبيق بداله)
            .allowsHitTesting(false)
        }
        // تشتغل بس والبطاقة ظاهرة: من تطلع من الشاشة المهمة تنلغي (والفيديو يوقف)
        .task(id: app.id) {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { zoom = false }
            if shots.isEmpty {
                var list = app.screenshots
                if list.isEmpty, let info = await StoreLookup.shared.info(bundleID: app.bundleID) { list = info.screenshots }
                if !list.isEmpty { withAnimation(.easeInOut(duration: 0.6)) { shots = Array(list.prefix(6)) } }
            }
            guard !reduceMotion, !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 7).repeatForever(autoreverses: true)) { zoom = true }
            while shots.count > 1 {
                try? await Task.sleep(nanoseconds: 4_500_000_000)
                if Task.isCancelled { break }
                withAnimation(.easeInOut(duration: 1.0)) { index = (index + 1) % shots.count }
            }
        }
        .task(id: app.id) {
            guard video, !reduceMotion else { return }
            if let u = await VideoLookup.shared.video(bundleID: app.bundleID), !Task.isCancelled { videoURL = u }
        }
        .onDisappear { videoURL = nil; videoReady = false }
    }
}

/// صور App Store ترجع صغيرة (مثل 392x696bb.jpg). سيرفر أبل يعطي أي عرض نطلبه: نطلب حجم الشاشة.
enum ScreenshotURL {
    static func large(_ u: URL, points: CGFloat) -> URL {
        guard let host = u.host, host.hasSuffix("mzstatic.com") else { return u }
        let last = u.lastPathComponent
        guard last.range(of: "^\\d+x\\d+[a-z]*\\.(jpg|jpeg|png|webp)$", options: [.regularExpression, .caseInsensitive]) != nil else { return u }
        let px = min(2400, Int((points * UIScreen.main.scale).rounded(.up)))
        return u.deletingLastPathComponent().appendingPathComponent("\(px)x0w.jpg")
    }
}

/// شريط التطبيق أسفل البطاقات الكبيرة: أيقونة + اسم + زر احصل على خلفية زجاجية
struct MediaAppBar: View {
    let app: CatalogApp
    var body: some View {
        HStack(spacing: 12) {
            AppIcon(url: app.iconURL, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(app.subtitle).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(spacing: 3) {
                GetButton(app: app, onMedia: true)
                Text("موقّع وجاهز").font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.65))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - عناوين الأقسام

/// عنوان قسم مثل App Store: عنوان عريض + سهم (يفتح الكل) + سطر ثانوي
struct SectionTitle: View {
    let title: String
    var subtitle: String? = nil
    var all: [CatalogApp]? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let all, !all.isEmpty {
                NavigationLink { AppListView(title: title, apps: all) } label: { heading(chevron: true) }
                    .buttonStyle(.plain)
            } else {
                heading(chevron: false)
            }
            if let subtitle { Text(subtitle).font(.system(size: 15)).foregroundStyle(Theme.ink3).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
    }

    private func heading(chevron: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title).font(Theme.display(23, .heavy)).foregroundStyle(Theme.ink).lineLimit(1)
            if chevron { Image(systemName: "chevron.forward").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.ink3) }
        }
    }
}

// MARK: - تمرير أفقي يوقف على كل بطاقة (iOS 17+)

struct PagingTargets: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17, *) { content.scrollTargetLayout() } else { content }
    }
}

struct PagingBehavior: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17, *) { content.scrollTargetBehavior(.viewAligned) } else { content }
    }
}

/// عرض البطاقة بالشرائط الأفقية: الشاشة ناقص الهوامش، والبطاقة الجاية تبين من الطرف
enum Shelf {
    static var pageWidth: CGFloat { UIScreen.main.bounds.width - 52 }
}

// MARK: - البطاقة المميزة (صفحة صفحة)

/// بطاقات مميزة تنسحب، والجاية تبين من الطرف: سطر صغير ملوّن + عنوان + صورة متحركة عليها التطبيق
struct FeaturedCarousel: View {
    let apps: [CatalogApp]
    var tint: Color
    private let kickers = ["مختار لك", "جديد بالمتجر", "الأكثر طلبًا", "نسخة بلس", "يستاهل التجربة"]

    var body: some View {
        if !apps.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(Array(apps.enumerated()), id: \.element.id) { i, a in
                        NavigationLink(value: a) { slide(a, kicker: kickers[i % kickers.count]) }
                            .buttonStyle(.plain)
                            .frame(width: Shelf.pageWidth)
                    }
                }
                .padding(.horizontal, 20)
                .modifier(PagingTargets())
            }
            .modifier(PagingBehavior())
        }
    }

    private func slide(_ a: CatalogApp, kicker: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(kicker).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(tint)
                Text(a.name).font(.system(size: 22)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(a.subtitle).font(.system(size: 22)).foregroundStyle(Theme.ink3).lineLimit(1)
            }
            ZStack(alignment: .bottom) {
                MotionMedia(app: a, video: false)
                LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                HStack(spacing: 10) {
                    AppIcon(url: a.iconURL, size: 38)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(a.category.title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    GetButton(app: a, onMedia: true)
                }
                .padding(14)
            }
            .frame(height: 236)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .contentShape(Rectangle())
    }
}

// MARK: - شريط تطبيقات (3 صفوف وينسحب)

/// مثل "What We're Playing": أعمدة كل وحدة 3 تطبيقات، تنسحب يمين ويسار
struct ShelfGrid: View {
    let title: String
    var subtitle: String? = nil
    let apps: [CatalogApp]
    var all: [CatalogApp]? = nil
    var rows = 3
    var limit = 12

    var body: some View {
        let shown = Array(apps.prefix(limit))
        if !shown.isEmpty {
            let cols = stride(from: 0, to: shown.count, by: rows).map { Array(shown[$0..<min($0 + rows, shown.count)]) }
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: title, subtitle: subtitle, all: all ?? apps)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(cols.indices, id: \.self) { c in
                            VStack(spacing: 0) {
                                ForEach(Array(cols[c].enumerated()), id: \.element.id) { i, a in
                                    AppRow(app: a)
                                    if i < cols[c].count - 1 { Divider().padding(.leading, 68) }
                                }
                            }
                            .frame(width: Shelf.pageWidth, alignment: .top)
                        }
                    }
                    .padding(.horizontal, 20)
                    .modifier(PagingTargets())
                }
                .modifier(PagingBehavior())
            }
        }
    }
}

// MARK: - بطاقة صغيرة (صورة + شريط التطبيق)

struct MiniFeatureCard: View {
    let app: CatalogApp
    var body: some View {
        NavigationLink(value: app) {
            ZStack(alignment: .bottom) {
                MotionMedia(app: app)
                MediaAppBar(app: app)
            }
            .frame(height: 250)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 18, y: 10)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
    }
}

// MARK: - أزرار الأقسام أعلى الألعاب والتطبيقات

/// قسم ألعاب حسب كلمات بالاسم أو المعرّف (السورس ما بيه تصنيف ألعاب مفصّل)
struct GameGenre: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    let color: Color
    let keys: [String]

    func matches(_ a: CatalogApp) -> Bool {
        let s = SearchNormalizer.normalize(a.name + " " + a.bundleID)
        return keys.contains { s.contains($0) }
    }

    static let all: [GameGenre] = [
        .init(id: "action", title: "حركة وأكشن", symbol: "flame.fill", color: Color(hex: 0xFF8A3D),
              keys: ["pubg", "free fire", "freefire", "call of duty", "shoot", "sniper", "gun", "war", "battle", "fight", "zombie", "ببجي", "فري فاير"]),
        .init(id: "racing", title: "سباقات", symbol: "car.fill", color: Color(hex: 0xFF4D5A),
              keys: ["racing", "race", "car ", "cars", "drift", "moto", "asphalt", "traffic", "speed", "سباق", "سيارات"]),
        .init(id: "sports", title: "رياضة", symbol: "soccerball", color: Color(hex: 0x2BC48A),
              keys: ["fifa", "fc mobile", "efootball", "football", "soccer", "basketball", "8 ball", "pool", "golf", "tennis", "كره"]),
        .init(id: "puzzle", title: "ألغاز", symbol: "puzzlepiece.extension.fill", color: Color(hex: 0x3B8CFF),
              keys: ["puzzle", "word", "sudoku", "block", "chess", "merge", "match", "brain", "crossword", "لغز", "كلمات"]),
        .init(id: "adventure", title: "مغامرة", symbol: "map.fill", color: Color(hex: 0x1FB5C9),
              keys: ["adventure", "quest", "rpg", "craft", "roblox", "survival", "island", "legend", "lana", "مغامره"]),
        .init(id: "board", title: "ألعاب لوحية وورق", symbol: "suit.club.fill", color: Color(hex: 0xA77BFF),
              keys: ["card", "poker", "uno", "domino", "ludo", "solitaire", "board", "carrom", "mahjong", "بلوت", "دومينو", "ورق"]),
        .init(id: "emulators", title: "محاكيات", symbol: "arcade.stick", color: Color(hex: 0xE0A93A),
              keys: ["emulator", "delta", "ppsspp", "retroarch", "dolphin", "provenance", "محاكي"]),
    ]
}

/// زر قسم صغير (كبسولة) بشريط أفقي
struct ChipLabel: View {
    let title: String
    let symbol: String
    let color: Color
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(color)
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(Theme.card, in: Capsule())
        .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
    }
}

struct GenreChips: View {
    let games: Bool
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                if games {
                    ForEach(GameGenre.all) { g in
                        NavigationLink { FilteredAppsView(title: g.title, source: .genre(g)) } label: {
                            ChipLabel(title: g.title, symbol: g.symbol, color: g.color)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    ForEach(SearchFilter.appChips) { f in
                        NavigationLink { FilteredAppsView(title: f.title, source: .filter(f)) } label: {
                            ChipLabel(title: f.shortTitle, symbol: f.symbol, color: f.color)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }
}

/// قائمة قسم: تنحسب بالخلفية لما تنفتح (مو كل ما ترسم الصفحة)
struct FilteredAppsView: View {
    enum Source { case genre(GameGenre), filter(SearchFilter) }
    @EnvironmentObject var model: AppModel
    let title: String
    let source: Source
    @State private var apps: [CatalogApp]?

    var body: some View {
        Group {
            if let apps {
                if apps.isEmpty {
                    EmptyState(symbol: "square.stack.3d.up.slash", title: "ماكو تطبيقات", message: "ما لگينا شي بهذا القسم حالياً.")
                        .frame(maxHeight: .infinity)
                        .background(Theme.paper.ignoresSafeArea())
                        .navigationTitle(title)
                } else {
                    AppListView(title: title, apps: apps)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.paper.ignoresSafeArea())
                    .navigationTitle(title)
            }
        }
        .task {
            let games = model.apps(in: .games), others = model.shelves.nonGames, src = source
            apps = await Task.detached(priority: .userInitiated) {
                switch src {
                case .genre(let g): return games.filter(g.matches)
                case .filter(let f): return SearchFilter.apply(f, to: others)
                }
            }.value
        }
    }
}

extension SearchFilter {
    /// أقسام التطبيقات بأعلى صفحة التطبيقات وشبكة البحث
    static let appChips: [SearchFilter] = [.social, .media, .design, .ai, .modded, .islamic, .gps, .emulators, .jailbreak, .tools]

    var shortTitle: String {
        switch self {
        case .social: return "تواصل"
        case .media: return "ترفيه"
        case .design: return "تصميم وتصوير"
        case .islamic: return "إسلامية"
        case .modded: return "بلس ومعدّلة"
        case .ai: return "ذكاء اصطناعي"
        case .gps: return "خرائط"
        case .emulators: return "محاكيات"
        case .jailbreak: return "جلبريك وتوقيع"
        case .tools: return "أدوات"
        case .games: return "ألعاب"
        case .all: return "الكل"
        }
    }

    var color: Color {
        switch self {
        case .social: return Color(hex: 0x8F7CFF)
        case .media: return Color(hex: 0xFF8A3D)
        case .design: return Color(hex: 0xE0A93A)
        case .islamic: return Color(hex: 0x2BC48A)
        case .modded: return Color(hex: 0x3BB8E6)
        case .ai: return Color(hex: 0x5B93FF)
        case .gps: return Color(hex: 0x1FB5C9)
        case .emulators: return Color(hex: 0xFF4D5A)
        case .jailbreak: return Color(hex: 0x7D8894)
        case .tools: return Color(hex: 0xF27BB5)
        case .games: return Color(hex: 0xFF4D5A)
        case .all: return Theme.accent
        }
    }
}

// MARK: - شبكة "تصفح" بالبحث

/// مربعات ملوّنة لكل قسم: عليها أيقونتين مايلات من تطبيقات القسم
struct BrowseGrid: View {
    @EnvironmentObject var model: AppModel
    @Binding var filter: SearchFilter
    @State private var icons: [SearchFilter: [URL]] = [:]
    private let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
    private let items: [SearchFilter] = [.games] + SearchFilter.appChips

    var body: some View {
        LazyVGrid(columns: cols, spacing: 12) {
            ForEach(items) { f in
                Button { filter = f } label: { tile(f) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .task(id: model.catalog.count) {
            let catalog = model.catalog, list = items
            icons = await Task.detached(priority: .utility) {
                var out: [SearchFilter: [URL]] = [:]
                for f in list {
                    out[f] = Array(SearchFilter.apply(f, to: catalog).compactMap(\.iconURL).prefix(2))
                }
                return out
            }.value
        }
    }

    private func tile(_ f: SearchFilter) -> some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [f.color.opacity(0.75), f.color], startPoint: .topLeading, endPoint: .bottomTrailing)
            let urls = icons[f] ?? []
            ZStack {
                if urls.count > 1 {
                    AppIcon(url: urls[1], size: 42).rotationEffect(.degrees(12)).offset(x: 24, y: 10)
                        .shadow(color: .black.opacity(0.2), radius: 6, y: 4)
                }
                if let u = urls.first {
                    AppIcon(url: u, size: 48).rotationEffect(.degrees(-10))
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 5)
                } else {
                    Image(systemName: f.symbol).font(.system(size: 38, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 14).padding(.trailing, 34)
            Text(f.shortTitle).font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                .padding(14)
        }
        .frame(height: 118)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

// MARK: - فحص المحاكي

/// نسخة Debug: `-uiTestScroll <اسم>` ينزل الصفحة للقسم المحدد حتى الـ workflow يصوّره
struct UITestScroll: ViewModifier {
    let proxy: ScrollViewProxy
    func body(content: Content) -> some View {
        #if DEBUG
        content.task {
            guard let target = UserDefaults.standard.string(forKey: "uiTestScroll") else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            proxy.scrollTo(target, anchor: .top)
        }
        #else
        content
        #endif
    }
}
