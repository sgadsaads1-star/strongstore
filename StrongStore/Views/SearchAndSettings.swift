import SwiftUI

// MARK: - البحث

struct SearchView: View {
    @EnvironmentObject private var source: SourceService
    @State private var query = ""

    private let tiles: [(Shelf, Color)] = [(.games, .red), (.social, .purple), (.entertainment, .orange),
                                           (.design, .yellow), (.tools, .pink), (.education, .blue), (.other, .teal)]

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("البحث").font(.system(size: 32, weight: .heavy))
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundColor(Theme.secondary)
                        TextField("تطبيقات، ألعاب…", text: $query).autocorrectionDisabled()
                        if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(Theme.secondary) } }
                    }
                    .padding(11).background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))

                    if query.isEmpty {
                        SectionHeader(title: "مقترحات")
                        RowsCard { ForEach(source.popular(games: false).prefix(3)) { AppLinkRow(app: $0, iconSize: 48) } }
                        Text("تصفّح").font(.system(size: 22, weight: .bold))
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                            ForEach(tiles, id: \.0) { shelf, color in
                                NavigationLink {
                                    AllAppsView(title: shelf.title, apps: shelf == .games ? source.games : source.apps(shelf))
                                } label: {
                                    ZStack(alignment: .bottomTrailing) {
                                        RoundedRectangle(cornerRadius: 16).fill(LinearGradient(colors: [color, color.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                                        Image(systemName: shelf.symbol).font(.system(size: 34)).foregroundColor(.white.opacity(0.9))
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(14)
                                        Text(shelf.title).font(.headline).foregroundColor(.white).padding(12)
                                    }.frame(height: 110)
                                }.buttonStyle(.plain)
                            }
                        }
                    } else {
                        let results = source.search(query)
                        Text("\(results.count) نتيجة").font(.caption).foregroundColor(Theme.secondary)
                        LazyVStack(spacing: 14) { ForEach(results.prefix(200)) { AppLinkRow(app: $0, iconSize: 48) } }
                    }
                }
                .padding(16).padding(.bottom, 120)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationBarHidden(true)
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - الإعدادات

struct SettingsView: View {
    @EnvironmentObject private var source: SourceService
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var updates: UpdateChecker
    @EnvironmentObject private var nav: StoreNavigation
    @Environment(\.dismiss) private var dismiss
    @AppStorage("autoInstall") private var autoInstall = true

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "s.circle.fill").font(.system(size: 44)).foregroundColor(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("StrongStore").font(.headline)
                            Text("\(Config.developerHandle) · المتجر والتوقيع").font(.caption).foregroundColor(Theme.secondary)
                            Text("الإصدار \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · \(source.apps.count) تطبيق")
                                .font(.caption2).foregroundColor(Theme.secondary)
                        }
                    }
                    link("تواصل مع المطوّر \(Config.developerHandle)", "paperplane.fill", Config.developerURL)
                }
                Section("المصادر") {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("StrongStore").font(.subheadline.weight(.semibold))
                            Text(Config.sourceURL.absoluteString).font(.caption2).foregroundColor(Theme.secondary)
                        }
                        Spacer()
                        Image(systemName: "lock.fill").font(.caption).foregroundColor(Theme.secondary)
                    }
                    Button("تحديث المصادر") { Task { await source.load() } }
                }
                Section("التوقيع") {
                    Picker("الشهادة الافتراضية", selection: $certificates.defaultID) {
                        Text("بدون").tag(UUID?.none)
                        ForEach(certificates.certificates) { c in Text(c.teamName.isEmpty ? c.name : c.teamName).tag(UUID?.some(c.id)) }
                    }
                    Toggle("التثبيت تلقائيًا بعد التوقيع", isOn: $autoInstall)
                }
                Section("التحديثات") {
                    Button("التحقق من التحديثات الآن") {
                        Task { await updates.check(); nav.show(updates.available == nil ? "عندك آخر إصدار" : "تحديث متوفر") }
                    }
                }
                Section("التخزين") {
                    HStack { Text("حجم المكتبة"); Spacer(); Text(ByteCountFormatter.string(fromByteCount: library.totalSize, countStyle: .file)).foregroundColor(Theme.secondary) }
                    Button("مسح كاش الصور") { URLCache.shared.removeAllCachedResponses(); nav.show("تم مسح الكاش") }
                    Button("حذف كل تطبيقات المكتبة", role: .destructive) { library.deleteAll() }
                }
                Section("حول") {
                    link("قناة المتجر على تيليجرام", "paperplane", Config.telegramURL)
                    link("موقع StrongStore", "globe", Config.websiteURL)
                    link("الشروط والأحكام", "doc.text", Config.termsURL)
                }
            }
            .navigationTitle("الإعدادات")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
    }

    private func link(_ title: String, _ symbol: String, _ url: String) -> some View {
        Button { if let u = URL(string: url) { UIApplication.shared.open(u) } } label: {
            Label(title, systemImage: symbol).foregroundColor(Theme.accent)
        }
    }
}
