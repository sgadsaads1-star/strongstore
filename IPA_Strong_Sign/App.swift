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
                .task { Notifier.requestPermission(); await model.loadCachedCatalog(); await model.refresh() }
                .onChange(of: phase) { p in
                    if p == .background { UpdateWatcher.schedule() }
                    if p == .active, model.lastUpdated.map({ Date().timeIntervalSince($0) > 600 }) ?? false { Task { await model.refresh() } }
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

    var body: some View {
        TabView(selection: $tab) {
            TodayView().tabItem { Label("اليوم", systemImage: "doc.text.image") }.tag(0)
            BrowseView(games: true).tabItem { Label("الألعاب", systemImage: "gamecontroller") }.tag(1)
            BrowseView(games: false).tabItem { Label("التطبيقات", systemImage: "square.stack.3d.up") }.tag(2)
            LibraryView().tabItem { Label("المكتبة", systemImage: "signature") }.tag(3)
            SearchView().tabItem { Label("البحث", systemImage: "magnifyingglass") }.tag(4)
        }
        .overlay {
            if showIntro {
                IntroSplash { withAnimation(.easeOut(duration: 0.2)) { showIntro = false } }
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        #if DEBUG
        .task { SelfTest.startIfRequested() }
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

/// شريط المهمة العائم — يراقب TransferCenter بس، فتحديث التقدّم ما يعيد رسم المتجر
struct FloatingJob: View {
    @EnvironmentObject var transfers: TransferCenter
    var body: some View {
        if let job = transfers.jobs.first(where: { $0.isRunning || $0.isInstalling || $0.signedFile != nil }) {
            JobBanner(job: job).transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
