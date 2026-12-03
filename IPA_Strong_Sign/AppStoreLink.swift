import SwiftUI
import UIKit

/// تطبيق من App Store (من رابط يلصقه المستخدم)
struct AppStoreApp: Hashable {
    let trackID: String
    let name: String
    let bundleID: String
    let developer: String
    let icon: URL?
    let version: String
    let storeURL: URL
}

/// رابط App Store ← نلگى نفس التطبيق (أو نسخه المعدّلة) بسورسات المتجر.
/// ما ينزّل شي من أبل: بس يقرأ الاسم والمعرّف والأيقونة من iTunes Lookup العام.
enum AppStoreLink {
    struct Ref: Hashable { let id: String; let country: String? }

    /// apps.apple.com/iq/app/name/id123456789 أو itunes.apple.com/app/id123456789 أو ?id=123456789
    static func parse(_ text: String) -> Ref? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let r = t.range(of: "(https?://)?(apps|itunes)\\.apple\\.com/[^\\s]+", options: [.regularExpression, .caseInsensitive]) else { return nil }
        var s = String(t[r])
        if !s.lowercased().hasPrefix("http") { s = "https://" + s }
        guard let comps = URLComponents(string: s) else { return nil }
        let path = comps.path.split(separator: "/").map(String.init)
        var id = path.last(where: { $0.lowercased().hasPrefix("id") && Int($0.dropFirst(2)) != nil }).map { String($0.dropFirst(2)) }
        if id == nil, let q = comps.queryItems?.first(where: { $0.name == "id" })?.value, Int(q) != nil { id = q }
        guard let id, !id.isEmpty else { return nil }
        let first = path.first?.lowercased() ?? ""
        let country = first.count == 2 && first.allSatisfy(\.isLetter) ? first : nil
        return Ref(id: id, country: country)
    }

    static func lookup(_ ref: Ref) async -> AppStoreApp? {
        var countries: [String] = []
        for c in [ref.country, "us", "sa", "iq"].compactMap({ $0 }) where !countries.contains(c) { countries.append(c) }
        for c in countries {
            var u = URLComponents(string: "https://itunes.apple.com/lookup")!
            u.queryItems = [.init(name: "id", value: ref.id), .init(name: "country", value: c)]
            guard let url = u.url,
                  let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 15)),
                  let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let r = (j["results"] as? [[String: Any]])?.first,
                  let bundle = r["bundleId"] as? String, !bundle.isEmpty else { continue }
            let icon = (r["artworkUrl512"] as? String) ?? (r["artworkUrl100"] as? String) ?? ""
            return AppStoreApp(trackID: ref.id, name: (r["trackName"] as? String) ?? bundle, bundleID: bundle,
                               developer: (r["sellerName"] as? String) ?? (r["artistName"] as? String) ?? "",
                               icon: URL.httpURL(icon), version: (r["version"] as? String) ?? "",
                               storeURL: URL.httpURL((r["trackViewUrl"] as? String) ?? "") ?? URL(string: "https://apps.apple.com/app/id\(ref.id)")!)
        }
        return nil
    }

    /// تطبيقات المتجر اللي تطابق: نفس المعرّف (أو معرّف معدّل يبدأ بيه) أولاً، بعدين نفس الاسم
    static func matches(for app: AppStoreApp, in catalog: [CatalogApp]) -> [CatalogApp] {
        let bundle = app.bundleID.lowercased()
        let base = VersionGrouping.baseName(app.name)
        func sameBundle(_ c: CatalogApp) -> Bool {
            let b = c.bundleID.lowercased()
            return !b.isEmpty && (b == bundle || b.hasPrefix(bundle + "."))
        }
        var exact: [CatalogApp] = [], byName: [CatalogApp] = []
        for head in catalog {
            let all = [head] + head.olderVersions
            if all.contains(where: sameBundle) { exact.append(head) }
            else if !base.isEmpty, all.contains(where: { VersionGrouping.baseName($0.name) == base }) { byName.append(head) }
        }
        return Array((exact + byName).prefix(40))
    }

    /// رسالة طلب جاهزة للمالك على تيليجرام
    static func requestURL(_ app: AppStoreApp) -> URL {
        let text = "مرحبا، أريد تطبيق \(app.name) بالمتجر\n\(app.storeURL.absoluteString)"
        var u = URLComponents(url: Owner.telegram, resolvingAgainstBaseURL: false)!
        u.queryItems = [.init(name: "text", value: text)]
        return u.url ?? Owner.telegram
    }
}

/// صفحة نتيجة رابط App Store داخل البحث
struct AppStoreLinkView: View {
    @EnvironmentObject var model: AppModel
    let ref: AppStoreLink.Ref
    @State private var app: AppStoreApp?
    @State private var loading = true
    @State private var matches: [CatalogApp] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if loading {
                    HStack(spacing: 10) { ProgressView(); Text("نقرأ الرابط من App Store…").foregroundStyle(Theme.ink2) }
                        .frame(maxWidth: .infinity).padding(.top, 60)
                } else if let app {
                    header(app)
                    if !matches.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("متوفر بالمتجر").font(Theme.display(22))
                            Text("اضغط «احصل» وينضاف لمكتبتك وتگدر تنزله.").font(.system(size: 13)).foregroundStyle(Theme.ink3)
                                .padding(.bottom, 6)
                            ForEach(matches) { a in
                                AppRow(app: a)
                                Divider()
                            }
                        }
                    } else {
                        missing(app)
                    }
                } else {
                    EmptyState(symbol: "link.badge.plus", title: "ما گدرنا نقرأ الرابط",
                               message: "تأكد إنه رابط تطبيق من App Store وإن الإنترنت شغال، وجرّب مرة ثانية.")
                        .padding(.top, 40)
                }
            }
            .padding(20)
        }
        .task(id: "\(ref.id)|\(model.catalog.count)") {
            if app == nil {
                loading = true
                app = await AppStoreLink.lookup(ref)
            }
            if let app {
                let catalog = model.catalog
                matches = await Task.detached(priority: .userInitiated) { AppStoreLink.matches(for: app, in: catalog) }.value
            }
            loading = false
        }
    }

    private func header(_ app: AppStoreApp) -> some View {
        HStack(spacing: 14) {
            AppIcon(url: app.icon, size: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.ink).lineLimit(2)
                if !app.developer.isEmpty { Text(app.developer).font(.system(size: 13)).foregroundStyle(Theme.ink3).lineLimit(1) }
                Label("من App Store" + (app.version.isEmpty ? "" : " · \(app.version)"), systemImage: "applelogo")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink3)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }

    private func missing(_ app: AppStoreApp) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "shippingbox").font(.system(size: 34)).foregroundStyle(Theme.ink3)
            Text("هذا التطبيق مو موجود بالمتجر حالياً").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
            Text("اطلبه وينضاف للمتجر، وبعدها تلگاه هنا وتنزله لمكتبتك.")
                .font(.system(size: 14)).foregroundStyle(Theme.ink2).multilineTextAlignment(.center)
            Link(destination: AppStoreLink.requestURL(app)) {
                Label("اطلب هذا التطبيق", systemImage: "paperplane.fill")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.onSolid)
                    .frame(maxWidth: .infinity).padding(.vertical, 13)
                    .background(Theme.accent, in: Capsule())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
    }
}

/// بطاقة "عندك رابط من App Store؟" بصفحة البحث
struct AppStorePasteCard: View {
    @Binding var query: String
    @State private var invalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "link").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("عندك رابط من App Store؟").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text("الصقه هنا ونطلعلك التطبيق من المتجر حتى لو ما يشتغل عندك App Store.")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
                }
            }
            PasteButton(payloadType: String.self) { items in
                let text = items.first ?? ""
                DispatchQueue.main.async {
                    if AppStoreLink.parse(text) != nil { query = text.trimmingCharacters(in: .whitespacesAndNewlines); invalid = false }
                    else { invalid = true }
                }
            }
            .tint(Theme.accent)
            .labelStyle(.titleAndIcon)
            if invalid {
                Text("الي نسخته مو رابط تطبيق من App Store.").font(.system(size: 12.5)).foregroundStyle(Theme.danger)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }
}
