import SwiftUI

@main
struct StrongStoreApp: App {
    @StateObject private var source = SourceService()
    @StateObject private var updates = UpdateChecker()
    @StateObject private var certificates = CertificateStore()
    @StateObject private var installer = InstallCoordinator()
    @StateObject private var library = LibraryStore()
    @StateObject private var nav = StoreNavigation()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Bigger image cache so icons and screenshots don't reload on every scroll.
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20)
        Signer.cleanStaleWorkDirs()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(source)
                .environmentObject(updates)
                .environmentObject(certificates)
                .environmentObject(installer)
                .environmentObject(library)
                .environmentObject(nav)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "ar"))
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .task {
                    await source.load()
                    await updates.check()
                }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { source.refreshToday() }   // new day → new «تطبيق اليوم»
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var nav: StoreNavigation
    @EnvironmentObject private var installer: InstallCoordinator
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var updates: UpdateChecker

    var body: some View {
        TabView(selection: $nav.selectedTab) {
            TodayView().tabItem { Label("اليوم", systemImage: "doc.text.image") }.tag(0)
            GamesView().tabItem { Label("الألعاب", systemImage: "gamecontroller.fill") }.tag(1)
            AppsView().tabItem { Label("التطبيقات", systemImage: "square.stack.3d.up.fill") }.tag(2)
            LibraryView().tabItem { Label("المكتبة", systemImage: "signature") }.tag(3)
            SearchView().tabItem { Label("البحث", systemImage: "magnifyingglass") }.tag(4)
        }
        .overlay(alignment: .top) { updateBanner }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if let t = nav.toast {
                    Text(t).font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Capsule().fill(.ultraThinMaterial))
                }
                InstallStatusBar()
            }
            .padding(.bottom, 58)
            .animation(.spring(), value: nav.toast)
        }
        .sheet(isPresented: $nav.showSettings) { SettingsView() }
        .confirmationDialog("اختر طريقة التثبيت", isPresented: Binding(get: { nav.getTarget != nil }, set: { if !$0 { nav.getTarget = nil } }),
                            titleVisibility: .visible, presenting: nav.getTarget) { app in
            Button("تحميل وتثبيت مباشر") { installDirect(app) }
            Button("تنزيل للمكتبة فقط") { downloadToLibrary(app) }
            Button("إلغاء", role: .cancel) {}
        } message: { app in
            Text(app.name)
        }
    }

    @ViewBuilder private var updateBanner: some View {
        if let u = updates.available, !installer.isBusy {
            Button {
                guard let url = URL(string: u.url) else { return }
                Task { await installer.install(title: "تحديث StrongStore \(u.version)", url: url,
                                               sha256: u.sha256, size: u.size, certificates: certificates) }
            } label: {
                Label("تحديث متوفر \(u.version) — اضغط للتثبيت", systemImage: "arrow.down.circle.fill")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(Theme.accent))
                    .foregroundColor(.white)
            }
            .padding(.top, 4)
        }
    }

    private func installDirect(_ app: AppEntry) {
        guard let v = app.latest, let url = URL(string: v.downloadURL) else { return nav.show("رابط التطبيق غير متوفر") }
        guard certificates.defaultCertificate != nil else { nav.selectedTab = 3; return nav.show("لا توجد شهادة — أضفها من المكتبة") }
        Task { await installer.install(title: app.name, url: url, sha256: v.sha256, size: v.size, certificates: certificates) }
    }

    private func downloadToLibrary(_ app: AppEntry) {
        guard let v = app.latest, let url = URL(string: v.downloadURL) else { return nav.show("رابط التطبيق غير متوفر") }
        nav.show("جاري التنزيل للمكتبة…")
        Task {
            do {
                try await library.download(url, title: app.name, sha256: v.sha256, size: v.size)
                nav.show("انحفظ التطبيق بالمكتبة — وقّعه من هناك بعدين")
            } catch {
                nav.show((error as? LocalizedError)?.errorDescription ?? "تعذّر تحميل \(app.name)")
            }
        }
    }
}
