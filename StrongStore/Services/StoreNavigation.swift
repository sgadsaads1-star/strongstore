import SwiftUI

/// App-wide navigation state: the open app page, settings, and the
/// "اختر طريقة التثبيت" dialog behind every احصل button.
@MainActor
final class StoreNavigation: ObservableObject {
    /// `-startTab N` launch argument (used by the simulator screenshot job).
    @Published var selectedTab = UserDefaults.standard.integer(forKey: "startTab")
    @Published var openApp: AppEntry?
    @Published var showSettings = false
    @Published var getTarget: AppEntry?
    @Published var toast: String?

    func open(_ app: AppEntry) { openApp = app }
    func get(_ app: AppEntry) { getTarget = app }

    func openTelegram() {
        if let url = URL(string: Config.telegramURL) { UIApplication.shared.open(url) }
    }

    func show(_ message: String) {
        toast = message
        Task { try? await Task.sleep(nanoseconds: 2_500_000_000); if toast == message { toast = nil } }
    }
}
