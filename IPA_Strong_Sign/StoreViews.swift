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
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(dateLine).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink3)
                            Text("اليوم").font(Theme.display(34, .heavy)).foregroundStyle(Theme.ink)
                        }
                        Spacer()
                        AccountButton()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)

                    CatalogGate {
                        let sh = model.shelves
                        VStack(spacing: 26) {
                            if let first = sh.todayApps.first { StoryCard(app: first, kicker: "تطبيق اليوم", headline: "نسختك المفضّلة، بمميزات أكثر.") }
                            ListCard(title: "أحدث التحديثات", subtitle: "أُضيفت مؤخرًا", apps: sh.recentAll)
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
            .frame(height: 440)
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
                    AsyncImage(url: item.imageURL) { phase in
                        if case .success(let img) = phase { img.resizable().scaledToFill() } else { item.tint.opacity(0.25) }
                    }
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

/// بطاقة قائمة (عنوان + 4 تطبيقات)
struct ListCard: View {
    let title: String
    let subtitle: String
    let apps: [CatalogApp]
    var body: some View {
        if !apps.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(subtitle.uppercased()).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.ink3)
                    Text(title).font(Theme.display(24, .heavy)).foregroundStyle(Theme.ink)
                }
                ForEach(Array(apps.enumerated()), id: \.element.id) { i, a in
                    AppRow(app: a)
                    if i < apps.count - 1 { Divider().padding(.leading, 74) }
                }
            }
            .padding(20)
            .card(radius: 26)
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
                    Text("IPA STRONG").font(.system(size: 12, weight: .bold)).tracking(2).foregroundStyle(.white.opacity(0.7))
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
                CatalogGate {
                    let sh = model.shelves
                    let pool = games ? model.apps(in: .games) : sh.nonGames
                    let feat = games ? sh.featuredGames : sh.featuredApps
                    VStack(alignment: .leading, spacing: 30) {
                        Banners(apps: Array(feat.prefix(6)), tint: games ? Theme.games : Theme.accent)
                        RowsSection(title: "الأحدث", subtitle: "آخر النسخ المضافة", apps: games ? sh.recentGames : sh.recentApps)
                        RowsSection(title: games ? "ألعاب مميزة" : "الأكثر طلبًا", subtitle: "اختيار IPA Strong", apps: feat, ranked: true)
                        if !games {
                            VStack(alignment: .leading, spacing: 12) {
                                SectionHeader(title: "الأقسام")
                                VStack(spacing: 0) {
                                    ForEach([AppCategory.social, .media, .tools, .education, .other]) { c in
                                        let n = model.apps(in: c).count
                                        if n > 0 {
                                            NavigationLink(value: c) {
                                                HStack(spacing: 14) {
                                                    Image(systemName: c.symbol).font(.system(size: 16)).foregroundStyle(.white)
                                                        .frame(width: 34, height: 34).background(c.tint, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                                    Text(c.title).font(.system(size: 16)).foregroundStyle(Theme.ink)
                                                    Spacer()
                                                    Text("\(n)").font(.system(size: 14)).foregroundStyle(Theme.ink3)
                                                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink3)
                                                }
                                                .padding(.vertical, 11)
                                            }
                                            .buttonStyle(.plain)
                                            Divider().padding(.leading, 48)
                                        }
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                        } else {
                            RowsSection(title: "كل الألعاب", subtitle: "\(pool.count) لعبة", apps: Array(pool.prefix(30)))
                        }
                    }
                    .padding(.vertical, 10)
                }
            }
            .background(Theme.paper.ignoresSafeArea())
            .refreshable { await model.refresh() }
            .navigationTitle(games ? "الألعاب" : "التطبيقات")
            .toolbar { ToolbarItem(placement: .primaryAction) { AccountButton() } }
            .navigationDestination(for: CatalogApp.self) { AppDetailView(app: $0) }
            .navigationDestination(for: AppCategory.self) { CategoryView(category: $0) }
        }
    }
}

/// بانرات أفقية كبيرة
struct Banners: View {
    let apps: [CatalogApp]
    var tint: Color
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(apps) { a in
                    NavigationLink(value: a) {
                        VStack(alignment: .leading, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.category.title.uppercased()).font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
                                Text(a.name).font(Theme.display(20)).foregroundStyle(Theme.ink).lineLimit(1)
                                Text(a.subtitle).font(.system(size: 14)).foregroundStyle(Theme.ink3).lineLimit(1)
                            }
                            ZStack {
                                BlurredIcon(url: a.iconURL)
                                AppIcon(url: a.iconURL, size: 84).shadow(color: .black.opacity(0.3), radius: 16, y: 10)
                            }
                            .frame(width: 320, height: 190)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .frame(width: 320)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
    }
}

/// أعمدة من 3 صفوف قابلة للسحب (مثل قوائم آب ستور)
struct RowsSection: View {
    let title: String
    let subtitle: String
    let apps: [CatalogApp]
    var ranked = false
    @State private var showAll = false

    var body: some View {
        if !apps.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: title, subtitle: subtitle) { showAll = true }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHGrid(rows: Array(repeating: GridItem(.fixed(78), spacing: 0), count: 3), spacing: 18) {
                        ForEach(Array(apps.enumerated()), id: \.element.id) { i, a in
                            VStack(spacing: 0) {
                                AppRow(app: a, rank: ranked ? i + 1 : nil, iconSize: 58)
                                if i % 3 != 2 { Divider().padding(.leading, 70) }
                            }
                            .frame(width: UIScreen.main.bounds.width - 60, height: 78)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .navigationDestination(isPresented: $showAll) { AppListView(title: title, apps: apps) }
        }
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
        if !d.isEmpty, d != Owner.store { return d }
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
                            ShareLink(item: app.downloadURL ?? URL(string: "https://t.me/ipastrong")!) {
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
    private let suggestions = ["انستغرام", "تيك توك", "واتساب", "يوتيوب", "سناب", "ببجي", "ماينكرافت", "سبوتيفاي", "نتفلكس", "تيليجرام"]

    var body: some View {
        NavigationStack {
            Group {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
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
                    let results = model.search(query)
                    if results.isEmpty {
                        EmptyState(symbol: "magnifyingglass", title: "لا توجد نتائج", message: "جرّب اسمًا آخر بالعربية أو الإنجليزية.")
                            .frame(maxHeight: .infinity)
                    } else {
                        List {
                            Section {
                                ForEach(results.prefix(150)) { a in AppRow(app: a).listRowBackground(Theme.paper) }
                            } header: { Text("\(results.count) نتيجة") }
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
