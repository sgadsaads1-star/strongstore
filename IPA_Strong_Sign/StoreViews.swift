import SwiftUI


/// غلاف مشترك: حالة التحميل والخطأ
struct CatalogGate<Content: View>: View {
    @EnvironmentObject var model: AppModel
    @ViewBuilder var content: () -> Content
    var body: some View {
        if model.catalog.isEmpty {
            VStack(spacing: 16) {
                if model.loading || model.loadError == nil {
                    ProgressView().controlSize(.large).tint(Theme.ink)
                    Text("جارٍ تحميل المكتبة…").foregroundStyle(Theme.ink3)
                } else {
                    EmptyState(symbol: "wifi.exclamationmark", title: "تعذّر التحميل", message: model.loadError ?? "")
                    Button("إعادة المحاولة") { Task { await model.refresh() } }.buttonStyle(InkButtonStyle()).frame(width: 200)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 420)
        } else {
            content()
        }
    }
}

// MARK: - اليوم

struct TodayView: View {
    @EnvironmentObject var model: AppModel

    private var dateLine: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ar"); f.dateFormat = "EEEE d MMMM"
        return f.string(from: Date())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    PageHeader(title: "اليوم", kicker: dateLine)

                    CatalogGate {
                        let sh = model.shelves
                        VStack(spacing: 26) {
                            if let first = sh.todayApps.first { StoryCard(app: first, kicker: "تطبيق اليوم", headline: "نسختك المفضّلة، بمميزات أكثر.") }
                            ListCard(title: "أحدث التحديثات", subtitle: "أُضيفت مؤخرًا", apps: sh.recentAll, all: sh.recentApps + sh.recentGames)
                            if let g = sh.todayGames.first { StoryCard(app: g, kicker: "لعبة اليوم", headline: "العب بمميزات لا تجدها في النسخة الأصلية.", tint: Theme.games) }
                            ListCard(title: "الألعاب الأكثر طلبًا", subtitle: "اختيار المتجر", apps: Array(sh.todayGames.dropFirst().prefix(4)))
                            if sh.todayApps.count > 1 { StoryCard(app: sh.todayApps[1], kicker: "اختيارنا", headline: "تواصل بخصوصية وتحكم أكثر.", tint: Theme.social) }
                            BrandCard()
                        }
                    }
                }
                .padding(.bottom, 30)
            }
            .background(Theme.paper.ignoresSafeArea())
            .refreshable { await model.refresh() }
            .navigationDestination(for: CatalogApp.self) { AppDetailView(app: $0) }
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

/// بطاقة كبيرة مثل بطاقات "اليوم" بآب ستور
struct StoryCard: View {
    let app: CatalogApp
    let kicker: String
    let headline: String
    var tint: Color = Theme.accent

    var body: some View {
        NavigationLink(value: app) {
            ZStack(alignment: .bottom) {
                BlurredIcon(url: app.iconURL)
                LinearGradient(colors: [tint.opacity(0.15), tint.opacity(0.55), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                AppIcon(url: app.iconURL, size: 150)
                    .rotationEffect(.degrees(-8))
                    .shadow(color: .black.opacity(0.35), radius: 30, y: 20)
                    .frame(maxHeight: .infinity, alignment: .center)
                    .offset(y: -40)
                VStack(alignment: .leading, spacing: 6) {
                    Text(kicker.uppercased()).font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                    Text(headline).font(Theme.display(26, .heavy)).foregroundStyle(.white).multilineTextAlignment(.leading)
                    HStack(spacing: 10) {
                        AppIcon(url: app.iconURL, size: 40)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                            Text(app.category.title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                        }
                        Spacer()
                        GetButton(app: app)
                    }
                    .padding(.top, 6)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 400)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 22, y: 12)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
    }
}

/// بطاقة خبر بصورة كبيرة (من news بالسورس) — مثل بطاقات zsign
struct NewsCard: View {
    @EnvironmentObject var model: AppModel
    let item: NewsItem
    var body: some View {
        Group {
            if let id = item.appID, let a = model.app(bundleID: id) {
                NavigationLink(value: a) { card }
            } else {
                Button { if let u = item.url { UIApplication.shared.open(u) } } label: { card }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .frame(height: 300)
                .overlay(
                    CachedImage(url: item.imageURL, points: 420) { item.tint.opacity(0.25) }
                )
                .clipped()
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(Theme.display(22, .heavy)).foregroundStyle(.white).lineLimit(2)
                if !item.caption.isEmpty { Text(item.caption).font(.system(size: 14)).foregroundStyle(.white.opacity(0.85)).lineLimit(3) }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [item.tint.opacity(0.9), Theme.ink], startPoint: .top, endPoint: .bottom))
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 22, y: 12)
    }
}

/// عنوان الصفحة (موحّد لكل التبويبات): عنوان كبير + سطر صغير + صورة الحساب
struct PageHeader: View {
    let title: String
    var kicker: String? = nil
    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                if let kicker { Text(kicker).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink3) }
                Text(title).font(Theme.display(34, .heavy)).foregroundStyle(Theme.ink)
            }
            Spacer()
            AccountButton()
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }
}

/// بطاقة قسم: عنوان + حتى 5 تطبيقات + "عرض الكل"
struct ListCard: View {
    let title: String
    let subtitle: String
    let apps: [CatalogApp]
    var all: [CatalogApp]? = nil
    var ranked = false
    var limit = 5

    var body: some View {
        let shown = Array(apps.prefix(limit))
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .lastTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(subtitle).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.ink3)
                        Text(title).font(Theme.display(22, .heavy)).foregroundStyle(Theme.ink)
                    }
                    Spacer()
                    if let all, all.count > shown.count {
                        NavigationLink { AppListView(title: title, apps: all) } label: {
                            Text("عرض الكل").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
                        }
                    }
                }
                .padding(.bottom, 2)
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, a in
                    AppRow(app: a, rank: ranked ? i + 1 : nil)
                    if i < shown.count - 1 { Divider().padding(.leading, ranked ? 98 : 68) }
                }
            }
            .padding(18)
            .card(radius: 24)
            .padding(.horizontal, 20)
        }
    }
}

struct BrandCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image("Owner").resizable().scaledToFill().frame(width: 36, height: 36).clipShape(Circle())
                    .overlay(Circle().stroke(.white.opacity(0.3), lineWidth: 1))
                VStack(alignment: .leading, spacing: 0) {
                    Text("STRONGSTORE").font(.system(size: 12, weight: .bold)).tracking(2).foregroundStyle(.white.opacity(0.7))
                    Text(Owner.handle).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                }
            }
            Text("جاهز للاشتراك؟").font(Theme.display(28, .heavy)).foregroundStyle(.white)
            Text("شهادة سنوية بضمان يصل إلى 10 أشهر، والمكتبة كاملة بين يديك.").font(.system(size: 14)).foregroundStyle(.white.opacity(0.75))
            Link(destination: URL(string: "https://t.me/ipastrong")!) {
                Label("قناة المتجر", systemImage: "paperplane.fill")
                    .font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(Color(hex: 0x0B1118))
                    .padding(.horizontal, 20).padding(.vertical, 12).background(.white, in: Capsule())
            }
            .padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.night, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 20)
    }
}

// MARK: - التطبيقات / الألعاب

struct BrowseView: View {
    @EnvironmentObject var model: AppModel
    let games: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    PageHeader(title: games ? "الألعاب" : "التطبيقات", kicker: games ? "ألعاب بمميزات إضافية" : "نسخ بلس لتطبيقاتك")
                    CatalogGate {
                        let sh = model.shelves
                        let pool = games ? model.apps(in: .games) : sh.nonGames
                        let feat = games ? sh.featuredGames : sh.featuredApps
                        let recent = games ? sh.recentGames : sh.recentApps
                        VStack(spacing: 24) {
                            FeaturedCarousel(apps: Array(feat.prefix(5)), tint: games ? Theme.games : Theme.accent)
                            ListCard(title: "الأحدث", subtitle: "أُضيفت مؤخرًا", apps: recent, all: recent)
                            ListCard(title: games ? "ألعاب مميزة" : "الأكثر طلبًا", subtitle: "اختيار المتجر", apps: feat, all: feat, ranked: true)
                            if games {
                                ListCard(title: "كل الألعاب", subtitle: "\(pool.count) لعبة", apps: Array(pool.prefix(5)), all: pool)
                            } else {
                                CategoriesCard()
                            }
                        }
                    }
                }
                .padding(.bottom, 30)
            }
            .background(Theme.paper.ignoresSafeArea())
            .refreshable { await model.refresh() }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: CatalogApp.self) { AppDetailView(app: $0) }
            .navigationDestination(for: AppCategory.self) { CategoryView(category: $0) }
        }
    }
}

/// شريط مميز بعرض الشاشة (صفحة صفحة) مع نقاط
struct FeaturedCarousel: View {
    let apps: [CatalogApp]
    var tint: Color
    @State private var page = 0

    var body: some View {
        if !apps.isEmpty {
            VStack(spacing: 10) {
                TabView(selection: $page) {
                    ForEach(Array(apps.enumerated()), id: \.element.id) { i, a in
                        NavigationLink(value: a) { slide(a) }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 20)
                            .tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 250)
                HStack(spacing: 6) {
                    ForEach(apps.indices, id: \.self) { i in
                        Capsule().fill(i == page ? Theme.ink : Theme.ink3.opacity(0.35))
                            .frame(width: i == page ? 18 : 6, height: 6)
                            .animation(.spring(response: 0.3), value: page)
                    }
                }
            }
        }
    }

    private func slide(_ a: CatalogApp) -> some View {
        ZStack(alignment: .bottomLeading) {
            BlurredIcon(url: a.iconURL)
            LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
            AppIcon(url: a.iconURL, size: 96)
                .rotationEffect(.degrees(-6))
                .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .offset(y: -34)
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.category.title).font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.75))
                    Text(a.name).font(Theme.display(20, .heavy)).foregroundStyle(.white).lineLimit(1)
                    Text(a.subtitle).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                }
                Spacer(minLength: 0)
                GetButton(app: a)
            }
            .padding(16)
        }
        .frame(height: 250)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(tint.opacity(0.15), lineWidth: 1))
    }
}

/// بطاقة الأقسام
struct CategoriesCard: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("الأقسام").font(Theme.display(22, .heavy)).foregroundStyle(Theme.ink).padding(.bottom, 4)
            let cats = [AppCategory.social, .media, .tools, .education, .other].filter { !model.apps(in: $0).isEmpty }
            ForEach(Array(cats.enumerated()), id: \.element) { i, c in
                NavigationLink(value: c) {
                    HStack(spacing: 14) {
                        Image(systemName: c.symbol).font(.system(size: 15)).foregroundStyle(.white)
                            .frame(width: 34, height: 34).background(c.tint, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        Text(c.title).font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.ink)
                        Spacer()
                        Text("\(model.apps(in: c).count)").font(.system(size: 14)).foregroundStyle(Theme.ink3)
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink3)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if i < cats.count - 1 { Divider().padding(.leading, 48) }
            }
        }
        .padding(18)
        .card(radius: 24)
        .padding(.horizontal, 20)
    }
}

struct AppListView: View {
    let title: String
    let apps: [CatalogApp]
    var body: some View {
        List {
            ForEach(apps) { a in AppRow(app: a).listRowBackground(Theme.paper) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CategoryView: View {
    @EnvironmentObject var model: AppModel
    let category: AppCategory
    @State private var limit = 60
    var body: some View {
        let all = model.apps(in: category)
        List {
            ForEach(all.prefix(limit)) { a in AppRow(app: a).listRowBackground(Theme.paper) }
            if all.count > limit {
                Button("عرض المزيد") { limit += 60 }.frame(maxWidth: .infinity).listRowBackground(Theme.paper)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle(category.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - صفحة التطبيق

struct AppDetailView: View {
    @EnvironmentObject var model: AppModel
    let app: CatalogApp
    @State private var expanded = false
    @State private var store: StoreInfo?

    private var shots: [URL] { app.screenshots.isEmpty ? (store?.screenshots ?? []) : app.screenshots }
    private var originalDev: String? {
        let d = app.developer.trimmingCharacters(in: .whitespaces)
        if !d.isEmpty, d != Owner.store, d != "IPA Strong" { return d }
        return store?.seller
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                // الرأس
                HStack(alignment: .top, spacing: 16) {
                    AppIcon(url: app.iconURL, size: 118).shadow(color: .black.opacity(0.15), radius: 14, y: 8)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name).font(Theme.display(22)).foregroundStyle(Theme.ink).lineLimit(3)
                        OwnerBadge(size: 20)
                        Spacer(minLength: 10)
                        HStack {
                            GetButton(app: app, big: true)
                            Spacer()
                            // نشارك اسم التطبيق وقناة المتجر — مو رابط ملف IPA، حتى التطبيقات ما تطلع برّه المتجر
                            ShareLink(item: URL(string: "https://t.me/ipastrong")!, message: Text("\(app.name) — متوفر على StrongStore")) {
                                Image(systemName: "square.and.arrow.up").font(.system(size: 19)).foregroundStyle(Theme.accent)
                            }
                        }
                    }
                }
                .frame(minHeight: 118)
                .padding(.horizontal, 20)

                AppJobs(key: app.id)

                // شريط المعلومات
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        stat("الإصدار", app.version, "v")
                        if let r = store?.rating, r > 0 { stat("التقييم", String(format: "%.1f ★", r), nil) }
                        if let age = store?.age { stat("العمر", age, nil) }
                        stat("الحجم", Format.size(app.size), nil)
                        stat("القسم", app.category.title, nil, symbol: app.category.symbol)
                        stat("التحديث", Format.ago(app.date), nil)
                        stat("المميزات", "\(app.parsed.features.count)", nil)
                    }
                    .padding(.horizontal, 10)
                }
                .padding(.vertical, 4)
                .overlay(alignment: .top) { Divider().padding(.horizontal, 20) }
                .overlay(alignment: .bottom) { Divider().padding(.horizontal, 20) }

                // صور المعاينة (من السورس أو App Store)
                PreviewShots(shots: shots)

                // الملخص
                if !app.parsed.summary.isEmpty {
                    Text(app.parsed.summary).font(.system(size: 16)).foregroundStyle(Theme.ink).padding(.horizontal, 20)
                }

                // المميزات
                if !app.parsed.features.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("المميزات").font(Theme.display(22))
                        ForEach(app.parsed.features, id: \.self) { f in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(app.category.tint).font(.system(size: 18))
                                Text(f).font(.system(size: 15)).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
                    .padding(.horizontal, 20)
                }

                // شارات
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(["موقّع وجاهز", "بدون جلبريك", "بدون كمبيوتر", "نسخة معدّلة"], id: \.self) { t in
                            Text(t).font(.system(size: 13, weight: .medium)).foregroundStyle(app.category.tint)
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(app.category.tint.opacity(0.1), in: Capsule())
                        }
                    }
                    .padding(.horizontal, 20)
                }

                // الوصف الكامل
                if !app.parsed.rest.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("الوصف").font(Theme.display(22))
                        Text(app.parsed.rest).font(.system(size: 15)).foregroundStyle(Theme.ink2).lineLimit(expanded ? nil : 5)
                        Button(expanded ? "أقل" : "المزيد") { withAnimation { expanded.toggle() } }.foregroundStyle(Theme.accent)
                    }
                    .padding(.horizontal, 20)
                }

                // إصدارات أقدم (لحد 3) — تظهر هنا بس، مو بالقوائم والبحث
                if !app.olderVersions.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("إصدارات أقدم").font(Theme.display(22)).padding(.bottom, 8)
                        ForEach(app.olderVersions) { old in
                            VStack(spacing: 0) {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("الإصدار \(old.version)").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                                        Text([Format.date(old.date), old.size > 0 ? Format.size(old.size) : nil]
                                            .compactMap { $0 }.joined(separator: " · "))
                                            .font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
                                    }
                                    Spacer()
                                    GetButton(app: old)
                                }
                                .padding(.vertical, 10)
                                AppJobs(key: old.id)
                                Divider()
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }

                // معلومات
                VStack(alignment: .leading, spacing: 0) {
                    Text("معلومات").font(Theme.display(22)).padding(.bottom, 8)
                    info("المتجر", "\(Owner.store) · \(Owner.handle)")
                    if let d = originalDev { info("المطوّر الأصلي", d) }
                    info("الحجم", Format.size(app.size))
                    info("القسم", app.category.title)
                    info("الإصدار", app.version)
                    info("Bundle ID", app.bundleID.isEmpty ? "—" : app.bundleID)
                    info("آخر تحديث", Format.date(app.date))
                }
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 16)
        }
        .background(Theme.paper.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { AppIcon(url: app.iconURL, size: 30) }
        }
        .task(id: app.id) { if app.screenshots.isEmpty || store == nil { store = await StoreLookup.shared.info(bundleID: app.bundleID) } }
    }

    private func stat(_ title: String, _ value: String, _ prefix: String?, symbol: String? = nil) -> some View {
        VStack(spacing: 5) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink3)
            if let symbol { Image(systemName: symbol).font(.system(size: 19)).foregroundStyle(Theme.ink2) }
            else { Text((prefix ?? "") + value).font(Theme.display(17)).foregroundStyle(Theme.ink2).lineLimit(1) }
            if symbol != nil { Text(value).font(.system(size: 11)).foregroundStyle(Theme.ink3) }
        }
        .frame(minWidth: 96)
        .padding(.vertical, 10)
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.line).frame(width: 1, height: 34) }
    }

    private func info(_ k: String, _ v: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(k).foregroundStyle(Theme.ink3)
                Spacer()
                Text(v).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
            }
            .font(.system(size: 15))
            .padding(.vertical, 12)
            Divider()
        }
    }
}

// MARK: - البحث

struct SearchView: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @State private var results: [CatalogApp] = []
    @State private var searching = false
    @State private var filter: SearchFilter = .all
    @State private var limit = 150
    private let suggestions = ["انستغرام", "تيك توك", "واتساب", "يوتيوب", "سناب", "ببجي", "ماينكرافت", "سبوتيفاي", "نتفلكس", "تيليجرام"]

    var body: some View {
        NavigationStack {
            Group {
                if query.trimmingCharacters(in: .whitespaces).isEmpty && filter == .all {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text("اقتراحات").font(Theme.display(22)).padding(.bottom, 6)
                                ForEach(suggestions, id: \.self) { s in
                                    Button { query = s } label: {
                                        HStack {
                                            Image(systemName: "magnifyingglass").foregroundStyle(Theme.ink3)
                                            Text(s).foregroundStyle(Theme.accent).font(.system(size: 18))
                                            Spacer()
                                        }
                                        .padding(.vertical, 11)
                                    }
                                    Divider()
                                }
                            }
                            .padding(.horizontal, 20)
                            CatalogGate {
                                ListCard(title: "جرّب هذه", subtitle: "مختارات", apps: model.shelves.suggestions)
                            }
                        }
                        .padding(.vertical, 10)
                    }
                } else {
                    if results.isEmpty && searching {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if results.isEmpty {
                        EmptyState(symbol: "magnifyingglass", title: "لا توجد نتائج",
                                   message: filter == .all ? "جرّب اسمًا آخر بالعربية أو الإنجليزية." : "ماكو نتائج ضمن «\(filter.title)». جرّب فلتر ثاني أو «الكل».")
                            .frame(maxHeight: .infinity)
                    } else {
                        List {
                            Section {
                                ForEach(results.prefix(limit)) { a in AppRow(app: a).listRowBackground(Theme.paper) }
                                if results.count > limit {
                                    Button("عرض المزيد") { limit += 150 }.frame(maxWidth: .infinity).listRowBackground(Theme.paper)
                                }
                            } header: {
                                HStack {
                                    Text("\(results.count) نتيجة")
                                    Spacer()
                                    if filter != .all {
                                        Button { filter = .all } label: {
                                            Label(filter.title, systemImage: "xmark.circle.fill").font(.system(size: 12, weight: .semibold))
                                        }
                                        .foregroundStyle(Theme.accent)
                                    }
                                }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("البحث")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "تطبيقات، ألعاب، نسخ بلس…")
            .autocorrectionDisabled()
            .navigationDestination(for: CatalogApp.self) { AppDetailView(app: $0) }
            .toolbar { ToolbarItem(placement: .navigationBarLeading) { SearchFilterMenu(selection: $filter) } }
            // البحث يبدأ بعد ما توقف كتابة (0.25 ث) ويشتغل بالخلفية — الكتابة تبقى سلسة
            .task(id: "\(query)|\(filter.rawValue)|\(model.catalog.count)") {
                let q = query, catalog = model.catalog, f = filter
                let empty = q.trimmingCharacters(in: .whitespaces).isEmpty
                guard !empty || f != .all else { results = []; return }
                searching = true; limit = 150
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                // بدون كلمة بحث + فلتر = كل تطبيقات الفلتر
                let r = await Task.detached(priority: .userInitiated) {
                    SearchFilter.apply(f, to: empty ? catalog : AppModel.search(q, in: catalog))
                }.value
                guard !Task.isCancelled else { return }
                results = r; searching = false
            }
        }
    }
}

/// مهام تطبيق واحد (تنزيل/توقيع) — منفصلة حتى تحديث التقدّم ما يعيد رسم الصفحة كلها
struct AppJobs: View {
    @EnvironmentObject var transfers: TransferCenter
    let key: String
    var body: some View {
        ForEach(transfers.jobs.filter { $0.id == key || $0.id == key + "-dl" || $0.id.hasPrefix(key + "#") }) { JobBanner(job: $0).padding(.horizontal, 20) }
    }
}
