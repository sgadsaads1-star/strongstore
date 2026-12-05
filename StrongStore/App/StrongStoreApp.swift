import SwiftUI

@main
struct StrongStoreApp: App {
    @StateObject private var source = SourceService()
    @StateObject private var updates = UpdateChecker()

    var body: some Scene {
        WindowGroup {
            AppListView()
                .environmentObject(source)
                .environmentObject(updates)
                .environment(\.layoutDirection, .rightToLeft)
                .preferredColorScheme(.dark)
                .task {
                    await source.load()
                    await updates.check()
                }
        }
    }
}
