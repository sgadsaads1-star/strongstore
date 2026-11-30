import SwiftUI
import UIKit

/// قوائم محسوبة مرة وحدة بعد تحميل السورس (حتى الشاشات ما تعيد الفرز كل مرة → بدون تقطيع)
struct Shelves {
    var byCategory: [AppCategory: [CatalogApp]] = [:]
    var nonGames: [CatalogApp] = []
    var todayApps: [CatalogApp] = []
    var todayGames: [CatalogApp] = []
    var featuredApps: [CatalogApp] = []
    var featuredGames: [CatalogApp] = []
    var recentAll: [CatalogApp] = []
    var recentApps: [CatalogApp] = []
    var recentGames: [CatalogApp] = []
    var suggestions: [CatalogApp] = []
}

@MainActor
final class AppModel: ObservableObject {
    static let featuredKeys = ["instagram", "tiktok", "telegram", "whatsapp", "youtube", "snapchat", "spotify", "facebook", "netflix", "twitter", "x++"]
    static let gameKeys = ["pubg", "minecraft", "8 ball", "subway", "roblox", "clash", "car parking", "pes", "fifa", "brawl"]

    // السورس
    @Published var catalog: [CatalogApp] = []
    @Published var news: [NewsItem] = []
    @Published var shelves = Shelves()
    @Published var loading = false
    @Published var loadError: String?
    @Published var lastUpdated: Date?

    // المكتبة والشهادات
    @Published var library: [LocalApp] = []
    @Published var certificates: [Certificate] = []
    @Published var toast: String?
    @Published var pendingCertFiles: [URL] = []

    // الإعدادات
    /// سورسات المستخدم الإضافية (السورس الرسمي مخفي وما ينحذف)
    @Published var sources: [String] { didSet { UserDefaults.standard.set(sources, forKey: "userSources") } }
    @Published var defaultCertID: UUID? { didSet { UserDefaults.standard.set(defaultCertID?.uuidString, forKey: "defaultCert") } }
    @Published var autoInstall: Bool { didSet { UserDefaults.standard.set(autoInstall, forKey: "autoInstall") } }
    @Published var serverVersion = 0
    @Published var serverOnline: Bool?
    /// نتيجة آخر فحص للتحديثات
    var lastCheck: (added: Int, updated: Int, first: Bool)?

    let transfers = TransferCenter.shared
    let docs: URL
    private var appsDir: URL { docs.appendingPathComponent("Apps", isDirectory: true) }
    private var certsDir: URL { docs.appendingPathComponent("Certificates", isDirectory: true) }
    private var iconsDir: URL { docs.appendingPathComponent("Icons", isDirectory: true) }
    /// معلومات ما بعد التوقيع لكل مهمة (حذف بعد التوقيع…)
    private var afterSign: [String: (deleteLocal: UUID?, install: Bool)] = [:]

    /// سيرفر التوقيع (مخفي عن الواجهة)
    var server: String { UserDefaults.standard.string(forKey: "serverOverride") ?? Secrets.signServer }
    var allSources: [String] { [Secrets.officialSource] + Secrets.builtInSources + sources }

    init() {
        docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let d = UserDefaults.standard
        let builtIn = Set([Secrets.officialSource] + Secrets.builtInSources)
        // نقل السورسات من النسخة القديمة بدون السورسات المدمجة
        let old = (d.stringArray(forKey: "userSources") ?? d.stringArray(forKey: "sources") ?? []).filter { !builtIn.contains($0) }
        sources = old
        d.removeObject(forKey: "sources"); d.removeObject(forKey: "server")
        defaultCertID = d.string(forKey: "defaultCert").flatMap(UUID.init(uuidString:))
        autoInstall = d.object(forKey: "autoInstall") as? Bool ?? true
        for dir in [appsDir, certsDir, iconsDir] { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        library = load("library.json") ?? []
        certificates = load("certificates.json") ?? []

        transfers.onDownloaded = { [weak self] key, file in self?.finishDownload(key: key, file: file) }
        transfers.onSignResponse = { [weak self] key, data, status in self?.finishSign(key: key, data: data, status: status) }
        transfers.restore()
    }

    // MARK: حفظ
    private func load<T: Decodable>(_ name: String) -> T? {
        guard let data = try? Data(contentsOf: docs.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    private func save() {
        if let d = try? JSONEncoder().encode(library) { try? d.write(to: docs.appendingPathComponent("library.json"), options: .atomic) }
        if let d = try? JSONEncoder().encode(certificates) { try? d.write(to: docs.appendingPathComponent("certificates.json"), options: .atomic) }
    }
    func flash(_ s: String) {
        toast = s
        Task { try? await Task.sleep(nanoseconds: 2_400_000_000); if toast == s { toast = nil } }
    }

    // MARK: السورس
    func refresh() async {
        guard !loading else { return }
        loading = true; loadError = nil
        defer { loading = false }
        let urls = allSources
        // كل السورسات بالتوازي
        let results: [(Int, Data)] = await withTaskGroup(of: (Int, Data)?.self) { group in
            for (i, s) in urls.enumerated() {
                group.addTask {
                    guard let url = URL(string: s) else { return nil }
                    var req = URLRequest(url: url); req.cachePolicy = .reloadIgnoringLocalCacheData; req.timeoutInterval = 45
                    guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode ?? 200 < 400 else { return nil }
                    return (i, data)
                }
            }
            var out: [(Int, Data)] = []
            for await r in group { if let r { out.append(r) } }
            return out.sorted { $0.0 < $1.0 }
        }
        let built: ([CatalogApp], [NewsItem], Shelves, Int) = await Task.detached(priority: .userInitiated) {
            var all: [CatalogApp] = []; var news: [NewsItem] = []; var parsed = 0; var seen = Set<String>()
            for (_, data) in results {
                guard let obj = try? JSONSerialization.jsonObject(with: data) else { continue }
                let dict = obj as? [String: Any]
                let apps = (obj as? [[String: Any]]) ?? (dict?["apps"] as? [[String: Any]]) ?? []
                let n = (dict?["news"] as? [[String: Any]]) ?? []
                let offset = all.count, nOffset = news.count
                // نفس التطبيق ممكن يجي من أكثر من سورس → نخلي أول نسخة بس
                for (k, a) in apps.enumerated() {
                    guard let app = CatalogApp(json: a, index: offset + k) else { continue }
                    let key = app.downloadURL?.absoluteString ?? "\(app.bundleID)|\(app.version)|\(app.name)"
                    if seen.insert(key).inserted { all.append(app) }
                }
                news += n.enumerated().compactMap { NewsItem(json: $0.element, index: nOffset + $0.offset) }
                parsed += 1
            }
            return (all, news, AppModel.buildShelves(all), parsed)
        }.value
        let failed = urls.count - built.3
        if built.0.isEmpty { loadError = "تعذّر تحميل المصدر. تحقّق من الاتصال وأعد المحاولة." }
        else {
            catalog = built.0; news = built.1; shelves = built.2; lastUpdated = Date()
            lastCheck = UpdateWatcher.compare(built.0.map { .init(bundleID: $0.bundleID, name: $0.name, version: $0.version) })
        }
        if failed > 0, !built.0.isEmpty { flash("تعذّر تحميل \(failed) من المصادر") }
        Task { await checkServer() }
    }

    nonisolated static func buildShelves(_ all: [CatalogApp]) -> Shelves {
        var s = Shelves()
        s.byCategory = Dictionary(grouping: all, by: \.category)
        s.nonGames = all.filter { $0.category != .games }
        let games = s.byCategory[.games] ?? []
        func recent(_ l: [CatalogApp], _ n: Int) -> [CatalogApp] {
            Array(l.filter { $0.date != nil }.sorted { $0.date! > $1.date! }.prefix(n))
        }
        func featured(_ list: [CatalogApp], _ keys: [String], _ n: Int) -> [CatalogApp] {
            var out: [CatalogApp] = []; var used = Set<String>()
            for k in keys where out.count < n {
                if let a = list.filter({ !used.contains($0.id) && $0.searchKey.contains(k) && $0.iconURL != nil })
                    .max(by: { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }) { out.append(a); used.insert(a.id) }
            }
            for a in list where out.count < n && !used.contains(a.id) && a.iconURL != nil { out.append(a); used.insert(a.id) }
            return out
        }
        s.featuredApps = featured(s.nonGames, featuredKeys, 12)
        s.featuredGames = featured(games, gameKeys, 12)
        s.todayApps = Array(s.featuredApps.prefix(3))
        s.todayGames = Array(s.featuredGames.prefix(6))
        s.recentAll = recent(all, 4)
        s.recentApps = recent(s.nonGames, 18)
        s.recentGames = recent(games, 18)
        s.suggestions = featured(all, featuredKeys + gameKeys, 5)
        return s
    }

    func apps(in c: AppCategory) -> [CatalogApp] { shelves.byCategory[c] ?? [] }
    func search(_ q: String) -> [CatalogApp] {
        let n = SearchNormalizer.normalize(q.trimmingCharacters(in: .whitespaces))
        guard !n.isEmpty else { return [] }
        return catalog.filter { $0.searchKey.contains(n) }
            .sorted { a, b in
                let ra = a.searchKey.hasPrefix(n) ? 0 : 1, rb = b.searchKey.hasPrefix(n) ? 0 : 1
                return ra != rb ? ra < rb : a.index < b.index
            }
    }
    func app(bundleID: String) -> CatalogApp? { catalog.first { $0.bundleID == bundleID } }

    // MARK: المكتبة
    func fileURL(_ app: LocalApp) -> URL { appsDir.appendingPathComponent(app.fileName) }
    func iconImage(_ app: LocalApp) -> UIImage? { app.iconFile.flatMap { UIImage(contentsOfFile: iconsDir.appendingPathComponent($0).path) } }
    func isInLibrary(_ a: CatalogApp) -> Bool { library.contains { $0.bundleID == a.bundleID && $0.version == a.version && !a.bundleID.isEmpty } }

    @discardableResult
    func addIPA(at url: URL, move: Bool, origin: String) throws -> LocalApp {
        let info = try IPAReader.read(url)
        let id = UUID()
        let fileName = id.uuidString + ".ipa"
        let dest = appsDir.appendingPathComponent(fileName)
        if move { try FileManager.default.moveItem(at: url, to: dest) } else { try FileManager.default.copyItem(at: url, to: dest) }
        var iconFile: String?
        if let icon = info.icon, let png = UIImage(data: icon)?.pngData() {
            iconFile = id.uuidString + ".png"
            try? png.write(to: iconsDir.appendingPathComponent(iconFile!))
        }
        let size = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let app = LocalApp(id: id, name: info.name, bundleID: info.bundleID, version: info.version, fileName: fileName, iconFile: iconFile, size: size, origin: origin)
        library.insert(app, at: 0); save()
        return app
    }

    func importFiles(_ urls: [URL]) {
        var ok = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do { try addIPA(at: url, move: false, origin: "imported"); ok += 1 }
            catch { flash("\(url.lastPathComponent): \(error.localizedDescription)") }
        }
        if ok > 0 { flash(ok == 1 ? "تمت إضافة التطبيق للمكتبة" : "تمت إضافة \(ok) تطبيقات") }
    }

    /// تنزيل للمكتبة (بالخلفية)
    func download(_ url: URL, title: String, icon: URL?, key: String) {
        transfers.download(url, key: key, title: title, icon: icon)
    }
    private func finishDownload(key: String, file: URL) {
        if let prep = pendingPrep.removeValue(forKey: key) { continuePrep(prep, file: file); return }
        let title = transfers.job(key)?.title ?? "التطبيق"
        // قراءة IPA ممكن تاخذ وقت لملفات كبيرة → خارج الـ main thread
        Task.detached(priority: .utility) {
            let info = try? IPAReader.read(file)
            await MainActor.run {
                guard info != nil, let added = try? self.addIPA(at: file, move: true, origin: "downloaded") else {
                    try? FileManager.default.removeItem(at: file)
                    self.transfers.update(key) { $0.stage = .failed("الملف الذي تم تنزيله ليس ملف IPA صالحًا") }
                    return
                }
                self.transfers.update(key) { $0.stage = .done; $0.progress = 1; $0.title = added.name }
                UpdateWatcher.remember(bundleID: added.bundleID)
                self.flash("أُضيف \(added.name) إلى المكتبة")
                Task { try? await Task.sleep(nanoseconds: 5_000_000_000); if self.transfers.job(key)?.stage == .done { self.transfers.dismiss(key) } }
                _ = title
            }
        }
    }

    func remove(_ app: LocalApp) {
        try? FileManager.default.removeItem(at: fileURL(app))
        if let i = app.iconFile { try? FileManager.default.removeItem(at: iconsDir.appendingPathComponent(i)) }
        library.removeAll { $0.id == app.id }; save()
    }
    var librarySize: Int64 { library.reduce(0) { $0 + $1.size } }
    func clearLibrary() { library.forEach(remove) }

    // MARK: الشهادات
    var defaultCertificate: Certificate? { certificates.first { $0.id == defaultCertID && $0.isUsable } ?? certificates.first { $0.isUsable } }

    func certFiles(_ c: Certificate) -> (URL, URL) { (certsDir.appendingPathComponent(c.p12File), certsDir.appendingPathComponent(c.profileFile)) }

    func addCertificate(p12: URL, profile: URL, password: String) throws {
        func read(_ u: URL) throws -> Data {
            let s = u.startAccessingSecurityScopedResource(); defer { if s { u.stopAccessingSecurityScopedResource() } }
            return try Data(contentsOf: u)
        }
        let p12Data = try read(p12), profData = try read(profile)
        try P12Validator.check(p12Data, password: password)
        let info = try ProvisionParser.parse(profData)
        let id = UUID()
        try p12Data.write(to: certsDir.appendingPathComponent(id.uuidString + ".p12"))
        try profData.write(to: certsDir.appendingPathComponent(id.uuidString + ".mobileprovision"))
        Keychain.set(password, for: id.uuidString)
        let c = Certificate(id: id, name: info.name, team: info.team, expires: info.expires, devices: info.devices, allDevices: info.allDevices,
                            appIDPrefix: info.appIDPrefix, p12File: id.uuidString + ".p12", profileFile: id.uuidString + ".mobileprovision")
        certificates.insert(c, at: 0)
        if defaultCertID == nil { defaultCertID = id }
        save()
        Task { await checkCertificate(c) }
    }
    func removeCertificate(_ c: Certificate) {
        let (p, m) = certFiles(c)
        try? FileManager.default.removeItem(at: p); try? FileManager.default.removeItem(at: m)
        Keychain.delete(c.id.uuidString)
        certificates.removeAll { $0.id == c.id }
        if defaultCertID == c.id { defaultCertID = certificates.first?.id }
        save()
    }

    /// يفحص إذا Apple ألغت الشهادة (OCSP عبر السيرفر)
    func checkCertificate(_ c: Certificate) async {
        let (p12, prof) = certFiles(c)
        guard let p12Data = try? Data(contentsOf: p12), let profData = try? Data(contentsOf: prof),
              let base = URL(string: server) else { return }
        let boundary = "chk-\(UUID().uuidString)"
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }
        func field(_ n: String, _ v: String) { add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(n)\"\r\n\r\n\(v)\r\n") }
        func file(_ n: String, _ d: Data) { add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(n)\"; filename=\"\(n)\"\r\n\r\n"); body.append(d); add("\r\n") }
        field("password", Keychain.get(c.id.uuidString)); file("p12", p12Data); file("profile", profData); add("--\(boundary)--\r\n")
        var req = URLRequest(url: base.appendingPathComponent("check")); req.httpMethod = "POST"; req.timeoutInterval = 60
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        guard let (data, resp) = try? await URLSession.shared.upload(for: req, from: body),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = j["status"] as? String else { return }
        if let i = certificates.firstIndex(where: { $0.id == c.id }) {
            certificates[i].ocsp = status; certificates[i].checkedAt = Date(); save()
            if status == "revoked" { flash("⚠️ الشهادة \(c.name) ملغاة من Apple") }
        }
    }

    // MARK: التوقيع
    /// نسخة وحدة من عملية التوقيع (الأصل أو نسخة مستنسخة)
    struct Variant { let key: String; let title: String; let options: SignOptions }
    /// تنزيلات تنتظر تعديل على الجهاز قبل التوقيع (سيرفر قديم)
    private struct Prep { let variants: [Variant]; let cert: Certificate; let icon: URL?; let bundleID: String; let version: String; let install: Bool }
    private var pendingPrep: [String: Prep] = [:]

    /// يوقّع (ويستنسخ إذا clones > 0). كل نسخة مهمة منفصلة.
    func sign(key: String, title: String, icon: URL?, source: SignSource, bundleID: String, version: String,
              cert: Certificate, options: SignOptions = SignOptions(), clones: Int = 0, localID: UUID? = nil, install: Bool? = nil) {
        guard !bundleID.isEmpty || !options.bundleID.isEmpty else { flash("معرّف الحزمة غير متوفر لهذا التطبيق"); return }
        let doInstall = install ?? autoInstall
        UpdateWatcher.remember(bundleID: bundleID)
        var variants: [Variant] = []
        for n in 0...max(0, clones) {
            var o = options
            if n > 0 {
                let base = o.bundleID.isEmpty ? bundleID : o.bundleID
                o.bundleID = base + ".clone\(n)"
                o.name = (o.name.isEmpty ? title : o.name) + " \(n + 1)"
            }
            if n != clones { o.deleteAfter = false }
            variants.append(Variant(key: n == 0 ? key : key + "#\(n)", title: o.name.isEmpty ? title : o.name, options: o))
        }
        variants.removeAll { transfers.isRunning($0.key) }
        guard !variants.isEmpty else { return }

        // السيرفر الجديد يسوي التعديلات بنفسه. القديم: نعدّل على الجهاز.
        let onDevice = options.needsServerV2 && serverVersion < 2
        if onDevice && !IPAPatcher.canPatch(options) {
            flash("حقن dylib/deb وتغيير الأيقونة غير متاحَين حاليًا"); return
        }
        for v in variants { afterSign[v.key] = (v.options.deleteAfter ? localID : nil, doInstall) }

        guard onDevice else {
            for v in variants { upload(v, source: source, bundleID: bundleID, version: version, title: title, icon: icon, cert: cert) }
            return
        }
        switch source {
        case .local(let file):
            for v in variants { patchAndUpload(v, file: file, deleteFile: false, bundleID: bundleID, version: version, icon: icon, cert: cert) }
        case .remote(let url):
            // ننزّل الملف مرة وحدة، وبعدين نعدّله لكل نسخة
            pendingPrep[variants[0].key] = Prep(variants: variants, cert: cert, icon: icon, bundleID: bundleID, version: version, install: doInstall)
            for v in variants.dropFirst() { transfers.upsert(Job(id: v.key, kind: .sign, title: v.title, iconURL: icon, stage: .waiting)) }
            transfers.download(url, key: variants[0].key, title: variants[0].title, icon: icon)
        }
    }

    /// يرفع للسيرفر (السيرفر يسوي التعديلات إذا كان جديد)
    private func upload(_ v: Variant, source: SignSource, bundleID: String, version: String, title: String, icon: URL?, cert: Certificate, deleteSource: URL? = nil) {
        let (p12, prof) = certFiles(cert)
        let req = SignRequest(source: source, bundleID: bundleID, version: version, title: title, p12: p12, profile: prof,
                              password: Keychain.get(cert.id.uuidString), options: v.options)
        transfers.upsert(Job(id: v.key, kind: .sign, title: v.title, iconURL: icon, stage: .uploading))
        let bg = BackgroundTime.begin("sign-prep")
        Task.detached(priority: .userInitiated) { [server] in
            defer { BackgroundTime.end(bg) }
            do {
                let boundary = "IPAStrong-\(UUID().uuidString)"
                let body = try Signer.buildBody(req, boundary: boundary)
                if let deleteSource { try? FileManager.default.removeItem(at: deleteSource) }
                let request = try Signer.request(server: server, path: "sign", boundary: boundary)
                await MainActor.run { self.transfers.upload(request, body: body, key: v.key, title: v.title, icon: icon) }
            } catch {
                await MainActor.run { self.transfers.update(v.key) { $0.stage = .failed(error.localizedDescription) } }
            }
        }
    }

    /// يعدّل IPA على الجهاز ثم يرفعه بالقيم الجديدة (المانيفست يستخدم المعرّف الجديد)
    private func patchAndUpload(_ v: Variant, file: URL, deleteFile: Bool, bundleID: String, version: String, icon: URL?, cert: Certificate, completion: (() -> Void)? = nil) {
        transfers.upsert(Job(id: v.key, kind: .sign, title: v.title, iconURL: icon, stage: .preparing))
        let o = v.options
        let bg = BackgroundTime.begin("patch")
        Task.detached(priority: .userInitiated) {
            defer { BackgroundTime.end(bg) }
            do {
                let patched = try IPAPatcher.patch(file, options: o, originalBundle: bundleID)
                if deleteFile { try? FileManager.default.removeItem(at: file) }
                await MainActor.run {
                    // التعديلات انطبقت، فالسيرفر القديم يوقّع بس
                    var keep = SignOptions(); keep.deleteAfter = o.deleteAfter
                    let plain = Variant(key: v.key, title: v.title, options: keep)
                    self.upload(plain, source: .local(patched), bundleID: o.bundleID.isEmpty ? bundleID : o.bundleID,
                                version: o.version.isEmpty ? version : o.version, title: v.title, icon: icon, cert: cert, deleteSource: patched)
                    completion?()
                }
            } catch {
                await MainActor.run { self.transfers.update(v.key) { $0.stage = .failed(error.localizedDescription) }; completion?() }
            }
        }
    }

    /// التنزيل خلص وكان ينتظر تعديل على الجهاز
    private func continuePrep(_ prep: Prep, file: URL) {
        var remaining = prep.variants.count
        for v in prep.variants {
            patchAndUpload(v, file: file, deleteFile: false, bundleID: prep.bundleID, version: prep.version, icon: prep.icon, cert: prep.cert) {
                remaining -= 1
                if remaining == 0 { try? FileManager.default.removeItem(at: file) }
            }
        }
    }

    private func finishSign(key: String, data: Data, status: Int) {
        let title = transfers.job(key)?.title ?? "التطبيق"
        let after = afterSign.removeValue(forKey: key)
        switch Signer.parse(data, status: status) {
        case .success(let manifest):
            let install = Signer.installURL(manifest)
            transfers.update(key) { $0.stage = .done; $0.progress = 1; $0.installURL = install }
            if let id = after?.deleteLocal, let app = library.first(where: { $0.id == id }) { remove(app) }
            if after?.install ?? autoInstall, let install {
                if UIApplication.shared.applicationState == .active { UIApplication.shared.open(install) }
                else { Notifier.post(title: title, body: "تم التوقيع. اضغط هنا للتثبيت.", installURL: install) }
            }
        case .failure(let e):
            transfers.update(key) { $0.stage = .failed(e.localizedDescription) }
            Notifier.post(title: title, body: e.localizedDescription)
        }
    }

    func signCatalog(_ a: CatalogApp, cert: Certificate, options: SignOptions = SignOptions(), clones: Int = 0, install: Bool? = nil) {
        guard let u = a.downloadURL else { flash("رابط التطبيق غير متوفر"); return }
        sign(key: a.id, title: a.name, icon: a.iconURL, source: .remote(u), bundleID: a.bundleID, version: a.version, cert: cert, options: options, clones: clones, install: install)
    }
    func signLocal(_ a: LocalApp, cert: Certificate, options: SignOptions = SignOptions(), clones: Int = 0, install: Bool? = nil) {
        sign(key: a.id.uuidString, title: a.name, icon: nil, source: .local(fileURL(a)), bundleID: a.bundleID, version: a.version,
             cert: cert, options: options, clones: clones, localID: a.id, install: install)
    }

    /// "تثبيت مكرر": يضيف حرفين/رقمين عشوائيين للمعرّف حتى تنثبت النسخة جنب الأصلية
    static func duplicateID(_ bundle: String) -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        return bundle + String((0..<2).map { _ in chars.randomElement()! })
    }

    // MARK: السيرفر
    func checkServer() async {
        guard let u = URL(string: server)?.appendingPathComponent("capabilities") else { serverOnline = false; return }
        var r = URLRequest(url: u); r.timeoutInterval = 60
        guard let (data, resp) = try? await URLSession.shared.data(for: r), let http = resp as? HTTPURLResponse else { serverOnline = false; return }
        if http.statusCode == 200, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            serverVersion = (j["version"] as? Int) ?? 1; serverOnline = true
        } else if http.statusCode == 404 {
            serverVersion = 1; serverOnline = true   // سيرفر قديم بدون /capabilities
        } else { serverOnline = false }
    }
}
