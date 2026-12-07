import Foundation
import SwiftUI

/// سجل العمليات: شنو انثبّت ومتى، وشنو فشل وليش (يبقى حتى بعد ما تنمسح المهام من الشاشة)
/// يُستخدم من الـ main thread بس (مثل TransferCenter)
final class ActivityLog: ObservableObject {
    static let shared = ActivityLog()

    struct Entry: Codable, Identifiable, Equatable {
        enum Kind: String, Codable { case installed, downloaded, signed, failed }
        var id = UUID()
        var key: String          // مفتاح المهمة (لإعادة المحاولة)
        var title: String
        var icon: URL?
        var kind: Kind
        var message: String?
        var date = Date()
    }

    @Published private(set) var entries: [Entry] = []
    private let storeKey = "activityLog"
    private let limit = 200

    private init() {
        if let d = UserDefaults.standard.data(forKey: storeKey), let e = try? JSONDecoder().decode([Entry].self, from: d) { entries = e }
    }

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: storeKey) }

    func record(_ kind: Entry.Kind, key: String, title: String, icon: URL?, message: String? = nil) {
        // نفس المهمة ونفس النتيجة خلال ثواني: مرة وحدة بس
        if let last = entries.first, last.key == key, last.kind == kind, last.message == message,
           Date().timeIntervalSince(last.date) < 5 { return }
        entries.insert(Entry(key: key, title: title, icon: icon, kind: kind, message: message), at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        save()
    }

    /// تغيّرت مرحلة مهمة: نسجّل الفشل والنجاح (بس عند الانتقال، مو كل تحديث)
    func stageChanged(from old: Job.Stage?, to job: Job) {
        guard old != job.stage else { return }
        switch job.stage {
        case .failed(let m): record(.failed, key: job.id, title: job.title, icon: job.iconURL, message: m)
        case .installFailed(let m): record(.failed, key: job.id, title: job.title, icon: job.iconURL, message: "فشل التثبيت: " + m)
        case .done where job.kind == .sign: record(.signed, key: job.id, title: job.title, icon: job.iconURL)
        default: break
        }
    }

    func clear() { entries = []; save() }
}

/// قسم السجل بالمكتبة ← العمليات
struct ActivityLogList: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var transfers: TransferCenter
    @ObservedObject private var log = ActivityLog.shared
    @State private var confirmClear = false

    var body: some View {
        if !log.entries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("السجل").font(Theme.display(20))
                    Spacer()
                    Button("مسح السجل") { confirmClear = true }.font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink3)
                }
                ForEach(log.entries) { row($0) }
            }
            .padding(.horizontal, 20)
            .confirmationDialog("مسح كل السجل؟", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("مسح", role: .destructive) { log.clear() }
            }
        }
    }

    private func row(_ e: ActivityLog.Entry) -> some View {
        let (symbol, color, label): (String, Color, String) = {
            switch e.kind {
            case .installed: return ("checkmark.circle.fill", Theme.ok, "انطلب التثبيت")
            case .downloaded: return ("arrow.down.circle.fill", Theme.accent, "انحفظ بالمكتبة")
            case .signed: return ("signature", Theme.accent, "تم التوقيع")
            case .failed: return ("exclamationmark.triangle.fill", Theme.danger, "فشل")
            }
        }()
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(color).frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(e.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text("\(label) · \(e.date.formatted(.relative(presentation: .named)))")
                    .font(.system(size: 12)).foregroundStyle(Theme.ink3)
                if let m = e.message, !m.isEmpty {
                    Text(m).font(.system(size: 12.5)).foregroundStyle(e.kind == .failed ? Theme.danger : Theme.ink3).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
            if e.kind == .failed, retryAction(e) != nil {
                Button("إعادة المحاولة") { retryAction(e)?() }
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 10).padding(.vertical, 6).background(Theme.paper2, in: Capsule())
                    .buttonStyle(.plain)
                    .disabled(transfers.isRunning(e.key))
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// يلگى التطبيق الأصلي (من السورس أو المكتبة) ويعيد نفس العملية
    private func retryAction(_ e: ActivityLog.Entry) -> (() -> Void)? {
        var key = e.key
        if let i = key.firstIndex(of: "#") { key = String(key[..<i]) }   // نسخة مستنسخة → الأصل
        let downloadOnly = key.hasSuffix("-dl")
        if downloadOnly { key = String(key.dropLast(3)) }
        if let a = model.catalog.first(where: { $0.id == key }) ?? model.catalog.first(where: { $0.name == e.title }) {
            if downloadOnly {
                guard let u = a.downloadURL else { return nil }
                return { model.download(u, title: a.name, icon: a.iconURL, key: a.id + "-dl") }
            }
            return {
                guard let c = model.defaultCertificate else { model.flash("ضيف شهادة أول"); return }
                var o = SignDefaults.current
                if let r = InstalledRegistry.shared.entry(for: a), r.installedID != a.bundleID { o.bundleID = r.installedID }
                model.signCatalog(a, cert: c, options: o)
            }
        }
        if let id = UUID(uuidString: key), let local = model.library.first(where: { $0.id == id }) {
            return {
                guard let c = model.defaultCertificate else { model.flash("ضيف شهادة أول"); return }
                model.signLocal(local, cert: c)
            }
        }
        return nil
    }
}
