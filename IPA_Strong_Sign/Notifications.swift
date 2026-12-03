import SwiftUI
import UserNotifications

// MARK: - سجل الإشعارات (الجديد والتحديثات)

/// عنصر بقسم الإشعارات: تطبيق جديد أو تحديث
struct InboxItem: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case new, update }
    var id: String
    var kind: Kind
    var bundleID: String
    var name: String
    var version: String
    var date: Date
    var read = false
}

/// يحفظ الإشعارات (لحد 150) — يكتب بيه UpdateWatcher حتى من الخلفية، والواجهة تقرأ منه
@MainActor
final class Inbox: ObservableObject {
    static let shared = Inbox()
    @Published private(set) var items: [InboxItem] = []
    nonisolated private static let key = "inboxItems"
    nonisolated static let limit = 150

    var unread: Int { items.filter { !$0.read }.count }

    private init() { reload() }

    func reload() { items = Self.load() }

    func markAllRead() {
        guard items.contains(where: { !$0.read }) else { return }
        items = items.map { var i = $0; i.read = true; return i }
        Self.save(items)
    }

    func clear() { items = []; Self.save([]) }

    nonisolated static func load() -> [InboxItem] {
        guard let d = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([InboxItem].self, from: d)) ?? []
    }

    nonisolated static func save(_ items: [InboxItem]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(Array(items.prefix(limit))), forKey: key)
    }

    /// يضيف عناصر جديدة بالأعلى (من أي thread) ويحدّث الواجهة
    nonisolated static func record(_ new: [InboxItem]) {
        guard !new.isEmpty else { return }
        var all = load()
        let ids = Set(all.map(\.id))
        all = new.filter { !ids.contains($0.id) } + all
        save(all)
        Task { @MainActor in Inbox.shared.reload() }
    }
}

// MARK: - فتح تطبيق من الإشعار

/// الضغط على إشعار: يفتح صفحة التطبيق مباشرة، أو قسم الإشعارات إذا جان الإشعار عن أكثر من تطبيق
@MainActor
final class NotificationRouter: ObservableObject {
    enum Route: Equatable { case app(bundleID: String, name: String), inbox }
    static let shared = NotificationRouter()
    @Published var pending: Route?

    nonisolated static func handle(_ info: [AnyHashable: Any]) {
        if let b = info["bundleID"] as? String {
            let n = info["name"] as? String ?? ""
            Task { @MainActor in shared.pending = .app(bundleID: b, name: n) }
        } else if info["openInbox"] as? Bool == true {
            Task { @MainActor in shared.pending = .inbox }
        }
    }
}

extension AppModel {
    /// يلگى التطبيق بالمتجر حسب المعرّف (حتى لو جان نسخة داخل صفحة تطبيق ثاني)، وإلا حسب الاسم
    func findApp(bundleID: String, name: String = "") -> CatalogApp? {
        let b = bundleID.lowercased()
        if let a = catalog.first(where: { $0.bundleID.lowercased() == b }) { return a }
        if let a = catalog.first(where: { $0.olderVersions.contains { $0.bundleID.lowercased() == b } }) { return a }
        let base = VersionGrouping.baseName(name)
        guard !base.isEmpty else { return nil }
        return catalog.first { VersionGrouping.baseName($0.name) == base }
    }
}

// MARK: - الواجهة

/// زر الجرس بأعلى الصفحات مع عدد غير المقروء
struct InboxButton: View {
    @ObservedObject private var inbox = Inbox.shared
    @State private var show = false
    var body: some View {
        Button { show = true } label: {
            Image(systemName: "bell.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                .frame(width: 34, height: 34)
                .background(Theme.card, in: Circle())
                .overlay(Circle().stroke(Theme.line, lineWidth: 1))
                .overlay(alignment: .topTrailing) {
                    if inbox.unread > 0 {
                        Text(inbox.unread > 99 ? "99+" : "\(inbox.unread)")
                            .font(.system(size: 10.5, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                            .background(Theme.danger, in: Capsule())
                            .offset(x: 6, y: -5)
                    }
                }
        }
        .accessibilityLabel(inbox.unread > 0 ? "الإشعارات، \(inbox.unread) جديد" : "الإشعارات")
        .accessibilityIdentifier("inboxBell")
        .sheet(isPresented: $show) { InboxSheet(title: "الإشعارات") }
    }
}

/// قسم الإشعارات (وصفحة "الجديد" اللي تطلع أول ما تفتح المتجر)
struct InboxSheet: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var inbox = Inbox.shared
    @Environment(\.dismiss) private var dismiss
    var title: String
    var onlyUnread = false
    @State private var shown: [InboxItem] = []

    var body: some View {
        NavigationStack {
            Group {
                if shown.isEmpty {
                    EmptyState(symbol: "bell.slash", title: "ماكو إشعارات بعد",
                               message: "لما ينضاف تطبيق جديد أو يوصل تحديث، يطلع هنا ويوصلك إشعار.")
                        .frame(maxHeight: .infinity)
                } else {
                    List {
                        ForEach(groups, id: \.0) { title, items in
                            Section(title) {
                                ForEach(items) { item in row(item).listRowBackground(Theme.paper) }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: CatalogApp.self) { AppDetailView(app: $0) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } }
                if !onlyUnread && !inbox.items.isEmpty {
                    ToolbarItem(placement: .cancellationAction) {
                        Menu { Button("مسح الكل", role: .destructive) { inbox.clear(); shown = [] } } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
            }
        }
        .onAppear {
            shown = onlyUnread ? inbox.items.filter { !$0.read } : inbox.items
            inbox.markAllRead()
        }
    }

    /// "جديد بالمتجر" و"تحديثات"
    private var groups: [(String, [InboxItem])] {
        let new = shown.filter { $0.kind == .new }, upd = shown.filter { $0.kind == .update }
        return [("جديد بالمتجر", new), ("تحديثات", upd)].filter { !$0.1.isEmpty }
    }

    @ViewBuilder private func row(_ item: InboxItem) -> some View {
        let app = model.findApp(bundleID: item.bundleID, name: item.name)
        let content = HStack(spacing: 12) {
            AppIcon(url: app?.iconURL, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(item.kind == .new ? "انضاف للمتجر" + (item.version.isEmpty ? "" : " · \(item.version)")
                                       : "تحديث جديد · الإصدار \(item.version)")
                    .font(.system(size: 12.5)).foregroundStyle(item.kind == .new ? Theme.ok : Theme.accent).lineLimit(1)
                Text(Format.ago(item.date)).font(.system(size: 11.5)).foregroundStyle(Theme.ink3)
            }
            Spacer(minLength: 0)
            if !item.read { Circle().fill(Theme.accent).frame(width: 8, height: 8) }
        }
        .padding(.vertical, 4)
        if let app {
            HStack(spacing: 8) {
                NavigationLink(value: app) { content }
                GetButton(app: app)
            }
        } else {
            content.opacity(0.6)
        }
    }
}
