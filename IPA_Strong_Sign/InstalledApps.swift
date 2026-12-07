import Foundation
import SwiftUI

/// التطبيقات اللي ثبّتها المستخدم عن طريق المتجر.
/// iOS ما يسمح نشوف كل التطبيقات المثبتة، فنحفظ بس اللي ثبّتناه نحن: المعرّف بالسورس، المعرّف بعد التوقيع، والإصدار.
/// منها نطلّع رف "تحديثات متوفرة"، الشارة على تبويب اليوم، وحالة زر "احصل" (مثبّت / تحديث).
@MainActor
final class InstalledRegistry: ObservableObject {
    static let shared = InstalledRegistry()

    struct Entry: Codable, Equatable {
        var bundleID: String          // المعرّف بالسورس
        var installedID: String       // المعرّف اللي انثبّت بيه (PPQ أو نسخة مكررة)
        var name: String
        var version: String
        var icon: URL?
        var date: Date
    }

    @Published private(set) var entries: [String: Entry] = [:]   // مفتاح = bundleID|اسم أساسي
    /// تثبيتات بدت وما خلصت بعد (مفتاح المهمة → التطبيق)
    private var pending: [String: Entry] = [:]
    private let key = "installedRegistry"
    private let pendingKey = "installedRegistryPending"

    private init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: key), let e = try? JSONDecoder().decode([String: Entry].self, from: data) { entries = e }
        if let data = d.data(forKey: pendingKey), let p = try? JSONDecoder().decode([String: Entry].self, from: data) { pending = p }
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(try? JSONEncoder().encode(entries), forKey: key)
        d.set(try? JSONEncoder().encode(pending), forKey: pendingKey)
    }

    /// اسم التطبيق بدون الإصدار والأقواس: "Beegram (4.2.2)" → "beegram"
    nonisolated static func baseName(_ name: String) -> String {
        var s = name.lowercased()
        s = s.replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"v?\d+(\.\d+)+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: "", options: .regularExpression)
        return s
    }

    nonisolated static func id(_ bundleID: String, _ name: String) -> String { bundleID + "|" + baseName(name) }

    // MARK: التسجيل

    /// بداية تثبيت من المتجر (قبل التنزيل/التوقيع)
    func begin(key: String, bundleID: String, name: String, version: String, icon: URL?) {
        guard !bundleID.isEmpty else { return }
        pending[key] = Entry(bundleID: bundleID, installedID: bundleID, name: name, version: version, icon: icon, date: Date())
        save()
    }

    /// التوقيع خلص وانطلب التثبيت: صار مثبّت
    func installed(key: String, installedID: String) {
        guard var e = pending.removeValue(forKey: key) else { return }
        e.installedID = installedID.isEmpty ? e.bundleID : installedID
        e.date = Date()
        entries[Self.id(e.bundleID, e.name)] = e
        save()
        ActivityLog.shared.record(.installed, key: key, title: e.name, icon: e.icon, message: "الإصدار \(e.version)")
    }

    func cancelled(key: String) {
        if pending.removeValue(forKey: key) != nil { save() }
    }

    func forget(_ e: Entry) {
        entries[Self.id(e.bundleID, e.name)] = nil
        save()
    }

    // MARK: المطابقة ويا السورس

    /// السجل الخاص بتطبيق من السورس (نفس المعرّف ونفس الاسم الأساسي، أو المعرّف بس إذا ماكو غيره)
    func entry(for app: CatalogApp) -> Entry? {
        guard !app.bundleID.isEmpty else { return nil }
        if let e = entries[Self.id(app.bundleID, app.name)] { return e }
        let same = entries.values.filter { $0.bundleID == app.bundleID }
        return same.count == 1 ? same.first : nil
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        a != b && b.compare(a, options: .numeric) == .orderedAscending
    }

    enum Status {
        case none, installed, update(from: String)
        var isNone: Bool { if case .none = self { return true }; return false }
    }

    func status(of app: CatalogApp) -> Status {
        guard let e = entry(for: app) else { return .none }
        return Self.isNewer(app.version, than: e.version) ? .update(from: e.version) : .installed
    }

    /// تطبيقات عندها إصدار أحدث بالسورس (أحدث نسخة لكل تطبيق مثبّت)
    func updates(in catalog: [CatalogApp]) -> [CatalogApp] {
        guard !entries.isEmpty else { return [] }
        var best: [String: CatalogApp] = [:]
        let ids = Set(entries.values.map(\.bundleID))
        for a in catalog where ids.contains(a.bundleID) {
            guard let e = entry(for: a), Self.isNewer(a.version, than: e.version) else { continue }
            let k = Self.id(e.bundleID, e.name)
            if let b = best[k], !Self.isNewer(a.version, than: b.version) { continue }
            best[k] = a
        }
        return best.values.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    /// المستخدم حذف التطبيق من جهازه: نشيله من السجل (إذا النظام ما جاوب، نخليه)
    func pruneRemoved() {
        let list = Array(entries)
        Task.detached(priority: .utility) {
            var gone: [String] = []
            for (k, e) in list where DeviceApps.state(of: e.installedID) == .absent { gone.append(k) }
            guard !gone.isEmpty else { return }
            await MainActor.run {
                for k in gone { self.entries[k] = nil }
                self.save()
            }
        }
    }
}

/// رف "تحديثات متوفرة" بتبويب اليوم
struct UpdatesShelf: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var registry = InstalledRegistry.shared

    var body: some View {
        let list = registry.updates(in: model.catalog)
        if !list.isEmpty {
            ListCard(title: "تحديثات متوفرة", subtitle: "\(list.count) من تطبيقاتك عندها إصدار أحدث", apps: list, all: list)
                .accessibilityIdentifier("updatesShelf")
        }
    }
}
