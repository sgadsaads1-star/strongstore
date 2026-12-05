import SwiftUI

@main
struct StrongStoreApp: App {
    @StateObject private var source = SourceService()
    @StateObject private var updates = UpdateChecker()
    @StateObject private var certificates = CertificateStore()
    @StateObject private var installer = InstallCoordinator()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(source)
                .environmentObject(updates)
                .environmentObject(certificates)
                .environmentObject(installer)
                .environment(\.layoutDirection, .rightToLeft)
                .preferredColorScheme(.dark)
                .tint(.cyan)
                .task {
                    await source.load()
                    await updates.check()
                }
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            AppListView()
                .tabItem { Label("التطبيقات", systemImage: "square.grid.2x2") }
            CertificatesView()
                .tabItem { Label("الشهادات", systemImage: "checkmark.seal") }
        }
        .overlay(alignment: .bottom) { InstallStatusBar().padding(.bottom, 56) }
    }
}
