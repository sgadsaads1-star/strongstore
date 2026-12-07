import SwiftUI
import SafariServices

@main
struct IPAStrongApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    @StateObject private var transfers = TransferCenter.shared
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue
    @Environment(\.scenePhase) private var phase

    init() {
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 400 << 20)
        // شريط علوي: شفاف بأعلى الصفحة، وضبابي واضح عند التمرير (بدون عنوان باهت خلف المحتوى)
        let edge = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        edge.largeTitleTextAttributes = [.foregroundColor: Theme.uiInk, .font: UIFont.systemFont(ofSize: 32, weight: .heavy)]
        edge.titleTextAttributes = [.foregroundColor: Theme.uiInk]
        let bar = UINavigationBarAppearance()
        bar.configureWithDefaultBackground()
        bar.backgroundColor = Theme.uiPaper.withAlphaComponent(0.85)
        bar.largeTitleTextAttributes = edge.largeTitleTextAttributes
        bar.titleTextAttributes = edge.titleTextAttributes
        UINavigationBar.appearance().standardAppearance = bar
        UINavigationBar.appearance().compactAppearance = bar
        UINavigationBar.appearance().scrollEdgeAppearance = edge
        let tab = UITabBarAppearance()
        tab.configureWithDefaultBackground()
        tab.backgroundColor = Theme.uiCard.withAlphaComponent(0.9)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(transfers)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "ar"))
                .preferredColorScheme(Appearance(rawValue: appearance)?.scheme)
                .tint(Theme.accent)
                .task {
                    Notifier.requestPermission()
                    if let v = SelfUpdater.shared.justUpdatedTo { model.flash("تحدّث المتجر للإصدار \(v) ✓") }
                    // فحص تحديث المتجر ما ينتظر تحميل الكتالوج
                    Task { await SelfUpdater.shared.check() }
                    await model.loadCachedCatalog(); await model.refresh()
                    InstalledRegistry.shared.pruneRemoved()
                }
                .onChange(of: phase) { p in
                    if p == .background { UpdateWatcher.schedule() }
                    if p == .active, model.lastUpdated.map({ Date().timeIntervalSince($0) > 600 }) ?? false {
                        Task { await model.refresh(); await SelfUpdater.shared.check() }
                    }
                }
                .onOpenURL { url in
                    // "فتح بواسطة IPA Strong" من الملفات أو تيليگرام
                    let ext = url.pathExtension.lowercased()
                    if ext == "ipa" { model.importFiles([url]) }
                    else if CertImporter.p12Exts.contains(ext) || CertImporter.profileExts.contains(ext) || ext == "zip" || ext == "txt" {
                        if let local = CertImporter.localCopy(url) { model.pendingCertFiles.append(local) }
                    }
                }
        }
    }
}

/// صفحة التثبيت المحلية بزر Install (لما iOS يرفض فتح رابط التثبيت مباشرة)
struct SafariSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var installer = InstallCenter.shared
    @State private var tab = UserDefaults.standard.integer(forKey: "startTab") // يُستخدم لالتقاط صور الشاشات
    @State private var showIntro = true
    @ObservedObject private var router = NotificationRouter.shared
    @ObservedObject private var inbox = Inbox.shared
    @State private var sheet: RootSheet?
    @State private var whatsNewShown = false
    @ObservedObject private var updater = SelfUpdater.shared
    @ObservedObject private var registry = InstalledRegistry.shared
    @State private var selfUpdateShown = false

    /// الصفحات اللي تطلع فوق المتجر: تطبيق من إشعار، قسم الإشعارات، أو "الجديد" أول ما تفتح
    enum RootSheet: Identifiable {
        case app(CatalogApp), inbox, whatsNew, selfUpdate
        var id: String {
            switch self { case .app(let a): return "app-" + a.id; case .inbox: return "inbox"; case .whatsNew: return "new"; case .selfUpdate: return "self-update" }
        }
    }

    var body: some View {
        TabView(selection: $tab) {
            TodayView().tabItem { Label("اليوم", systemImage: "doc.text.image") }.tag(0)
                .badge(registry.updates(in: model.catalog).count)
            BrowseView(games: true).tabItem { Label("الألعاب", systemImage: "gamecontroller") }.tag(1)
            BrowseView(games: false).tabItem { Label("التطبيقات", systemImage: "square.stack.3d.up") }.tag(2)
            LibraryView().tabItem { Label("المكتبة", systemImage: "signature") }.tag(3)
            SearchView().tabItem { Label("البحث", systemImage: "magnifyingglass") }.tag(4)
        }
        .overlay {
            if showIntro {
                IntroSplash { withAnimation(.easeOut(duration: 0.2)) { showIntro = false }; routeIfNeeded() }
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        #if DEBUG
        .task { SelfTest.startIfRequested() }
        #endif
        .sheet(item: $sheet) { s in
            Group {
                switch s {
                case .app(let a):
                    NavigationStack {
                        AppDetailView(app: a)
                            .navigationDestination(for: CatalogApp.self) { AppDetailView(app: $0) }
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { sheet = nil } } }
                    }
                case .inbox: InboxSheet(title: "الإشعارات")
                case .whatsNew: InboxSheet(title: "الجديد بالمتجر", onlyUnread: true)
                case .selfUpdate: SelfUpdateSheet()
                }
            }
            .environmentObject(model)
            .environmentObject(TransferCenter.shared)
        }
        .onChange(of: router.pending) { _ in routeIfNeeded() }
        .onChange(of: model.catalog.count) { _ in routeIfNeeded() }
        .onChange(of: inbox.unread) { _ in routeIfNeeded() }
        .onChange(of: updater.available) { _ in routeIfNeeded() }
        #if DEBUG
        .task(id: model.catalog.count) { UITestHooks.run(model) }
        #endif
        .sheet(isPresented: Binding(get: { installer.fallbackPage != nil }, set: { if !$0 { installer.fallbackPage = nil } })) {
            if let u = installer.fallbackPage { SafariSheet(url: u).ignoresSafeArea() }
        }
        .sheet(isPresented: Binding(get: { !model.pendingCertFiles.isEmpty }, set: { if !$0 { model.pendingCertFiles = [] } })) {
            AddCertificateSheet(initial: model.pendingCertFiles).environmentObject(model)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if tab != 3 { FloatingJob() }
                if let t = model.toast { Toast(text: t).transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 58)
            .animation(.spring(response: 0.35), value: model.toast)

        }
    }
}

extension RootView {
    /// يفتح اللي طلبه الإشعار، وإلا يعرض الجديد (مرة وحدة بكل فتحة) إذا وصل شي ما انقرأ
    func routeIfNeeded() {
        guard !showIntro, !model.catalog.isEmpty else { return }
        if let r = router.pending {
            router.pending = nil
            switch r {
            case .app(let b, let n):
                if let a = model.findApp(bundleID: b, name: n) { sheet = .app(a) } else { sheet = .inbox }
            case .inbox: sheet = .inbox
            }
            whatsNewShown = true
            return
        }
        // تحديث للمتجر نفسه: أول شي (مرة وحدة بكل فتحة)
        if sheet == nil, !selfUpdateShown, updater.available != nil, !updater.busy {
            selfUpdateShown = true
            sheet = .selfUpdate
            return
        }
        if sheet == nil, !whatsNewShown, inbox.unread > 0 {
            whatsNewShown = true
            sheet = .whatsNew
        }
    }
}

#if DEBUG
/// فحص المحاكي: `-uiTestInbox YES` يضيف إشعارات تجريبية من المتجر، و`-uiTestOpenBundle <معرّف>` يفتح تطبيق كأنه من إشعار
enum UITestHooks {
    @MainActor private static var opened = false
    @MainActor static func run(_ model: AppModel) {
        guard !model.catalog.isEmpty else { return }
        let d = UserDefaults.standard
        if d.bool(forKey: "uiTestInbox"), Inbox.shared.items.isEmpty {
            let picks = Array(model.catalog.filter { $0.iconURL != nil }.prefix(4))
            Inbox.record(picks.enumerated().map { i, a in
                InboxItem(id: "test|\(a.id)", kind: i < 3 ? .new : .update, bundleID: a.bundleID, name: a.name,
                          version: a.version, date: Date().addingTimeInterval(Double(-i * 3600)))
            })
        }
        if let b = d.string(forKey: "uiTestOpenBundle"), !b.isEmpty, !opened {
            opened = true
            NotificationRouter.shared.pending = .app(bundleID: b, name: "")
        }
    }
}
#endif

/// شريط المهمة العائم — يراقب TransferCenter بس، فتحديث التقدّم ما يعيد رسم المتجر
struct FloatingJob: View {
    @EnvironmentObject var transfers: TransferCenter
    var body: some View {
        if let job = transfers.jobs.first(where: { $0.isRunning || $0.isInstalling || $0.signedFile != nil }) {
            JobBanner(job: job).transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
