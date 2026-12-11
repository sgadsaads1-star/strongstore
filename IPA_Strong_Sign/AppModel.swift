import SwiftUI
import CryptoKit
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
    /// نتيجة آخر فحص للتحديثات
    var lastCheck: (added: Int, updated: Int, first: Bool)?

    let transfers = TransferCenter.shared
    let docs: URL
    private var appsDir: URL { docs.appendingPathComponent("Apps", isDirectory: true) }
    private var certsDir: URL { docs.appendingPathComponent("Certificates", isDirectory: true) }
    private var iconsDir: URL { docs.appendingPathComponent("Icons", isDirectory: true) }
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

        SelfUpdater.shared.attach(self)
        transfers.onDownloaded = { [weak self] key, file in self?.finishDownload(key: key, file: file) }
        transfers.restore()
        OnDeviceSigner.removeLeftoverWorkDirs()
        cleanupSignedFiles()
        loadJournalAndResume()
        importBundledCertificate()
        LiveDownloads.shared.start()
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
        // السورسات العامة المدمجة (بعد الرسمي) اختيارية: مهلة أقصر وفشلها ما ينعرض
        let extraRange = 1...(Secrets.builtInSources.count)
        // كل السورسات بالتوازي
        let results: [(Int, Data)] = await withTaskGroup(of: (Int, Data)?.self) { group in
            for (i, s) in urls.enumerated() {
                group.addTask {
                    guard let url = URL(string: s) else { return nil }
                    var req = URLRequest(url: url); req.cachePolicy = .useProtocolCachePolicy; req.timeoutInterval = extraRange.contains(i) ? 20 : 45  // يستفيد من ETag/الكاش بدل تنزيل 7MB كل مرة
                    guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode ?? 200 < 400 else { return nil }
                    return (i, data)
                }
            }
            var out: [(Int, Data)] = []
            for await r in group { if let r { out.append(r) } }
            return out.sorted { $0.0 < $1.0 }
        }
        let built = await Task.detached(priority: .userInitiated) { AppModel.buildCatalog(results) }.value
        // نحفظ نسخة بس إذا وصلت كل السورسات (حتى ما نضيّع سورس فشل مؤقتاً)
        // (السورسات العامة المدمجة ما تمنع الحفظ إذا فشلت)
        let got = Set(results.map(\.0))
        let required = urls.indices.filter { !extraRange.contains($0) }
        if required.allSatisfy(got.contains) { Self.saveSourceCache(results.map(\.1)) }
        let failed = required.filter { !got.contains($0) }.count
        if built.0.isEmpty { loadError = "تعذّر تحميل المصدر. تحقّق من الاتصال وأعد المحاولة." }
        else {
            catalog = built.0; news = built.1; shelves = built.2; lastUpdated = Date()
            lastCheck = UpdateWatcher.compare(built.0.map { .init(bundleID: $0.bundleID, name: $0.name, version: $0.version) })
        }
        if failed > 0, !built.0.isEmpty { flash("تعذّر تحميل \(failed) من المصادر") }
    }

    nonisolated static func buildCatalog(_ results: [(Int, Data)]) -> ([CatalogApp], [NewsItem], Shelves, Int) {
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
            // أحدث نسخة بس تطلع بالقوائم والبحث، والأقدم (لحد 3) داخل صفحة التطبيق
            let latest = VersionGrouping.group(all)
            return (latest, news, AppModel.buildShelves(latest), parsed)
    }

    // MARK: نسخة محفوظة من السورسات (تظهر فوراً عند الفتح، والتحديث يكمل بالخلفية)
    nonisolated private static var sourceCacheDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SourceCache", isDirectory: true)
    }
    nonisolated static func saveSourceCache(_ files: [Data]) {
        let dir = sourceCacheDir
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for (i, d) in files.enumerated() { try? d.write(to: dir.appendingPathComponent("\(i).json"), options: .atomic) }
        }
    }
    /// يعرض آخر نسخة محفوظة قبل ما يوصل التحديث من الإنترنت
    func loadCachedCatalog() async {
        guard catalog.isEmpty else { return }
        let dir = Self.sourceCacheDir
        let built = await Task.detached(priority: .userInitiated) { () -> ([CatalogApp], [NewsItem], Shelves, Int)? in
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
                .compactMap { name -> (Int, Data)? in
                    guard let i = Int(name.replacingOccurrences(of: ".json", with: "")),
                          let d = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return nil }
                    return (i, d)
                }
                .sorted { $0.0 < $1.0 }
            guard !files.isEmpty else { return nil }
            return AppModel.buildCatalog(files)
        }.value
        guard let built, !built.0.isEmpty, catalog.isEmpty else { return }
        catalog = built.0; news = built.1; shelves = built.2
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
        // «تطبيق اليوم» و«لعبة اليوم» تتبدل كل يوم: نفس الاختيار لكل المستخدمين باليوم الواحد
        s.todayApps = Array(dailyOrder(s.featuredApps).prefix(3))
        s.todayGames = Array(dailyOrder(s.featuredGames).prefix(6))
        s.recentAll = recent(all, 4)
        s.recentApps = recent(s.nonGames, 18)
        s.recentGames = recent(games, 18)
        s.suggestions = featured(all, featuredKeys + gameKeys, 5)
        return s
    }

    /// Same list in an order that changes once a day (local calendar day). Deterministic
    /// (FNV-1a of the app id mixed with the day number), so every device agrees on the day's pick.
    nonisolated static func dailyOrder(_ list: [CatalogApp], date: Date = Date()) -> [CatalogApp] {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        let y: Int = c.year ?? 0, m: Int = c.month ?? 0, d: Int = c.day ?? 0
        let ymd: Int = y * 10_000 + m * 100 + d
        let day = UInt64(ymd)
        func mix(_ x: UInt64) -> UInt64 {   // splitmix64
            var z = x &+ 0x9E37_79B9_7F4A_7C15
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        func fnv(_ s: String) -> UInt64 {
            var h: UInt64 = 0xCBF2_9CE4_8422_2325
            for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01B3 }
            return h
        }
        let seed = mix(day)
        let keyed: [(UInt64, CatalogApp)] = list.map { a in (mix(fnv(a.id) ^ seed), a) }
        let sorted: [(UInt64, CatalogApp)] = keyed.sorted { l, r in l.0 < r.0 }
        return sorted.map { p in p.1 }
    }

    func apps(in c: AppCategory) -> [CatalogApp] { shelves.byCategory[c] ?? [] }
    func search(_ q: String) -> [CatalogApp] { Self.search(q, in: catalog) }

    nonisolated static func search(_ q: String, in catalog: [CatalogApp]) -> [CatalogApp] {
        let terms = SearchNormalizer.terms(for: q)
        guard !terms.isEmpty else { return [] }
        func rank(_ a: CatalogApp) -> Int {
            if terms.contains(where: { a.searchKey.hasPrefix($0) }) { return 0 }   // الاسم يبدأ بالكلمة
            if terms.contains(where: { a.nameKey.contains($0) }) { return 1 }  // بالاسم
            return 2                                                                 // بالمطوّر أو المعرّف
        }
        return catalog.filter { a in terms.contains { a.searchKey.contains($0) } }
            .map { ($0, rank($0)) }
            .sorted { x, y in
                if x.1 != y.1 { return x.1 < y.1 }
                // الأحدث أولاً
                let dx = x.0.date ?? .distantPast, dy = y.0.date ?? .distantPast
                return dx != dy ? dx > dy : x.0.index < y.0.index
            }
            .map(\.0)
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
            // "فتح بواسطة" ينسخ الملف لـ Documents/Inbox: بعد ما انضاف للمكتبة ما نحتاج النسخة الثانية
            if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
        }
        if ok > 0 { flash(ok == 1 ? "تمت إضافة التطبيق للمكتبة" : "تمت إضافة \(ok) تطبيقات") }
    }

    /// تنزيل للمكتبة (بالخلفية)
    func download(_ url: URL, title: String, icon: URL?, key: String) {
        transfers.download(url, key: key, title: title, icon: icon)
    }
    private func finishDownload(key: String, file: URL) {
        if key == SelfUpdater.jobKey { SelfUpdater.shared.downloaded(file); return }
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

    /// شهادة مدموجة داخل التطبيق (من بوت الشهادات أو نسخة خاصة بزبون) — تنضاف تلقائياً مرة وحدة وتصير الافتراضية.
    ///
    /// يقبل (داخل StrongStore.app):
    /// - المجلد: BundledCertificate/ أو Certificate/ أو Certificates/ أو جذر التطبيق
    /// - ملف p12: أي ملف ‎*.p12 بالمجلد
    /// - البروفايل: أي ‎*.mobileprovision بالمجلد — وإذا ماكو، يستخدم embedded.mobileprovision مال التطبيق نفسه
    ///   (البوت يوقّع StrongStore بنفس الشهادة، فالبروفايل نفسه)
    /// - كلمة السر: password.txt أو pass.txt أو password، أو مفتاح "password" بـ cert.json / certificate.json /
    ///   cert.plist / certificate.plist. إذا ماكو: بدون كلمة سر.
    private func importBundledCertificate() {
        guard let root = Bundle.main.resourceURL else { return }
        let fm = FileManager.default
        func files(_ dir: URL) -> [URL] { (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] }

        var found: (p12: URL, dir: URL)?
        for name in ["BundledCertificate", "Certificate", "Certificates", "certificate", "cert"] {
            let dir = root.appendingPathComponent(name, isDirectory: true)
            if let p = files(dir).first(where: { $0.pathExtension.lowercased() == "p12" }) { found = (p, dir); break }
        }
        if found == nil, let p = files(root).first(where: { $0.pathExtension.lowercased() == "p12" }) { found = (p, root) }
        guard let f = found, let p12Data = try? Data(contentsOf: f.p12) else { return }
        let p12 = f.p12, dir = f.dir

        let password = Self.bundledPassword(in: dir)

        // البروفايل: كل الموجودين (بالمجلد، وembedded.mobileprovision مال التطبيق) — ونختار اللي يطابق شهادة الـ p12 فعلاً.
        // إذا اخترنا بروفايل مو مال نفس الشهادة، zsign يرفض يوقّع.
        let embedded = root.appendingPathComponent("embedded.mobileprovision")
        var candidates = files(dir).filter { $0.pathExtension.lowercased() == "mobileprovision" && $0.lastPathComponent != "embedded.mobileprovision" }
        if fm.fileExists(atPath: embedded.path) { candidates.append(embedded) }
        let loaded = candidates.compactMap { u in (try? Data(contentsOf: u)).map { (u, $0) } }
        guard !loaded.isEmpty else { return }
        let verdicts = loaded.map { CertPairing.matches(p12: p12Data, password: password, profile: $0.1) }
        guard let pick = loaded.indices.first(where: { verdicts[$0] == true })
                ?? loaded.indices.first(where: { verdicts[$0] == nil }) else {
            flash("الشهادة المدموجة ما تطابق أي بروفايل داخل التطبيق — ضيفها يدوياً")
            return
        }
        let prof = loaded[pick].0, profData = loaded[pick].1

        // نفس الشهادة ما تنضاف مرتين (حتى لو حذفها المستخدم بنفسه)
        let stamp = SHA256.hash(data: p12Data + profData).map { String(format: "%02x", $0) }.joined()
        let done = UserDefaults.standard.stringArray(forKey: "bundledCertsImported") ?? []
        guard !done.contains(stamp) else { return }

        do {
            try addCertificate(p12: p12, profile: prof, password: password)
            if let c = certificates.first { defaultCertID = c.id }
            UserDefaults.standard.set(done + [stamp], forKey: "bundledCertsImported")
            flash("تمت إضافة الشهادة تلقائياً ✓")
        } catch {
            flash("تعذّرت إضافة الشهادة المدموجة: \(error.localizedDescription)")
        }
    }

    private static func bundledPassword(in dir: URL) -> String {
        for name in ["password.txt", "pass.txt", "password", "Password.txt"] {
            if let s = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) {
                return s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        for name in ["cert.json", "certificate.json"] {
            if let d = try? Data(contentsOf: dir.appendingPathComponent(name)),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let p = (j["password"] ?? j["pass"]) as? String { return p }
        }
        for name in ["cert.plist", "certificate.plist"] {
            if let d = try? Data(contentsOf: dir.appendingPathComponent(name)),
               let j = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any],
               let p = (j["password"] ?? j["pass"]) as? String { return p }
        }
        return ""
    }

    func addCertificate(p12: URL, profile: URL, password: String) throws {
        func read(_ u: URL) throws -> Data {
            let s = u.startAccessingSecurityScopedResource(); defer { if s { u.stopAccessingSecurityScopedResource() } }
            return try Data(contentsOf: u)
        }
        let p12Data = try read(p12), profData = try read(profile)
        try P12Validator.check(p12Data, password: password, profile: profData)
        if CertPairing.matches(p12: p12Data, password: password, profile: profData) == false {
            throw AppError.message("ملف p12 والبروفايل (mobileprovision) مو من نفس الشهادة. اختار الملفين اللي جو ويا بعض.")
        }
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

    /// يفحص إذا Apple ألغت الشهادة (OCSP مباشرة من الآيفون — الشهادة ما تنرسل لأي سيرفر)
    func checkCertificate(_ c: Certificate) async {
        let (p12, prof) = certFiles(c)
        let status = await OnDeviceSigner.checkRevocation(p12: p12, profile: prof, password: Keychain.get(c.id.uuidString))
        if let i = certificates.firstIndex(where: { $0.id == c.id }) {
            certificates[i].ocsp = status; certificates[i].checkedAt = Date(); save()
            if status == "revoked" { flash("⚠️ الشهادة \(c.name) ملغاة من Apple") }
        }
    }

    // MARK: التوقيع (على الجهاز — zsign)
    /// نسخة وحدة من عملية التوقيع (الأصل أو نسخة مستنسخة)
    struct Variant: Codable { let key: String; let title: String; let options: SignOptions }
    /// تنزيلات تنتظر التوقيع على الجهاز (تنحفظ على القرص: إذا التنزيل خلص والتطبيق مسكّر، التوقيع يكمل)
    private struct Prep: Codable { let variants: [Variant]; let cert: Certificate; let icon: URL?; let bundleID: String; let localID: UUID?; let install: Bool }
    private var pendingPrep: [String: Prep] = [:] { didSet { saveJournal() } }

    /// توقيعات بدت وما خلصت (iOS سكّر التطبيق بالنص) — تكمل تلقائياً من ينفتح التطبيق
    private struct PendingSign: Codable {
        let variant: Variant; let source: String; let deleteSource: Bool
        let certID: UUID; let icon: URL?; let bundleID: String; let localID: UUID?; let install: Bool
    }
    private var pendingSigns: [PendingSign] = [] { didSet { saveJournal() } }
    private struct Journal: Codable { var prep: [String: Prep]; var signs: [PendingSign] }
    private var journalURL: URL { docs.appendingPathComponent("sign-journal.json") }
    private var journalLoaded = false

    private func saveJournal() {
        guard journalLoaded else { return }
        if let d = try? JSONEncoder().encode(Journal(prep: pendingPrep, signs: pendingSigns)) {
            try? d.write(to: journalURL, options: .atomic)
        }
    }

    /// يرجّع التنزيلات والتوقيعات اللي انقطعت، ويكمل التوقيع
    private func loadJournalAndResume() {
        if let d = try? Data(contentsOf: journalURL), let j = try? JSONDecoder().decode(Journal.self, from: d) {
            pendingPrep = j.prep
            pendingSigns = j.signs
        }
        journalLoaded = true
        let resumable = pendingSigns
        guard !resumable.isEmpty else { return }
        for p in resumable {
            guard FileManager.default.fileExists(atPath: p.source),
                  let cert = certificates.first(where: { $0.id == p.certID }) else {
                pendingSigns.removeAll { $0.variant.key == p.variant.key }; continue
            }
            signVariants([p.variant], file: URL(fileURLWithPath: p.source), deleteFile: p.deleteSource, cert: cert,
                         icon: p.icon, bundleID: p.bundleID, localID: p.localID, install: p.install)
        }
        flash("نكمل التوقيع اللي انقطع…")
    }
    /// الشهادة المستخدمة لكل مهمة (لإعادة التوقيع إذا التثبيت فشل)
    private var signingCert: [String: UUID] = [:]

    /// يوقّع (ويستنسخ إذا clones > 0). كل نسخة مهمة منفصلة.
    /// التطبيق والشهادة وكلمة السر ما يطلعون من الجهاز.
    func sign(key: String, title: String, icon: URL?, source: SignSource, bundleID: String, version: String,
              cert: Certificate, options: SignOptions = SignOptions(), clones: Int = 0, localID: UUID? = nil, install: Bool? = nil) {
        guard !bundleID.isEmpty || !options.bundleID.isEmpty else { flash("معرّف الحزمة غير متوفر لهذا التطبيق"); return }
        guard !transfers.isRunning(key), !checkingCert.contains(key) else { return }
        // نفحص الشهادة قبل التنزيل: ما نخلي المستخدم ينزّل مئات الميغات وبالأخير التثبيت يفشل
        checkingCert.insert(key)
        transfers.upsert(Job(id: key, kind: .sign, title: title, iconURL: icon, stage: .waiting))
        Task {
            let problem = await preflight(cert, bundleID: options.bundleID.isEmpty ? bundleID : options.bundleID)
            checkingCert.remove(key)
            // المستخدم وقّف العملية خلال الفحص
            guard transfers.job(key)?.stage == .waiting else { return }
            if let problem {
                transfers.update(key) { $0.stage = .failed(problem) }
                flash(problem)
                return
            }
            transfers.dismiss(key)   // مهمة "الفحص" تنشال، والتنزيل يبدي بنفس المفتاح
            startSign(key: key, title: title, icon: icon, source: source, bundleID: bundleID, version: version,
                      cert: certificates.first { $0.id == cert.id } ?? cert, options: options, clones: clones, localID: localID, install: install)
        }
    }

    private var checkingCert: Set<String> = []

    /// فحص الشهادة قبل التحميل (بدون نت، فوري): منتهية؟ أو انعرفت ملغاة من آخر فحص بصفحة الشهادات؟ يرجّع سبب المشكلة أو nil
    func preflight(_ c: Certificate, bundleID: String) async -> String? {
        if c.isExpired {
            return "الشهادة «\(c.name)» منتهية. ضيف شهادة جديدة من المكتبة ← الشهادات."
        }
        let cur = certificates.first { $0.id == c.id } ?? c
        if cur.isRevoked {
            return "الشهادة «\(c.name)» ملغاة من Apple (حسب آخر فحص)، التثبيت راح يفشل. بدّلها من المكتبة ← الشهادات."
        }
        return nil
    }

    private func startSign(key: String, title: String, icon: URL?, source: SignSource, bundleID: String, version: String,
                           cert: Certificate, options: SignOptions, clones: Int, localID: UUID?, install: Bool?) {
        let doInstall = install ?? autoInstall
        UpdateWatcher.remember(bundleID: bundleID)
        var options = options
        // حماية PPQ: لاحقة عشوائية ثابتة لكل تطبيق (حتى التحديث يستبدل نفس النسخة، مو يضيف وحدة جديدة)
        if options.ppq, options.bundleID.isEmpty, !bundleID.isEmpty { options.bundleID = Self.ppqID(bundleID) }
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
        variants.removeAll { $0.key != key && transfers.isRunning($0.key) }
        guard !variants.isEmpty else { return }
        if variants.contains(where: { $0.options.injections.contains { $0.pathExtension.lowercased() != "dylib" } }) {
            flash("حقن ملفات deb غير مدعوم بالتوقيع على الجهاز. استخدم ملف dylib."); return
        }
        for v in variants { InstallCenter.shared.cancel(v.key) }
        if doInstall { InstalledRegistry.shared.begin(key: variants[0].key, bundleID: bundleID, name: title, version: version, icon: icon) }

        switch source {
        case .local(let file):
            signVariants(variants, file: file, deleteFile: false, cert: cert, icon: icon, bundleID: bundleID, localID: localID, install: doInstall)
        case .remote(let url):
            // ننزّل الملف مرة وحدة، وبعدين نوقّع كل نسخة منه على الجهاز
            pendingPrep[variants[0].key] = Prep(variants: variants, cert: cert, icon: icon, bundleID: bundleID, localID: localID, install: doInstall)
            for v in variants.dropFirst() { transfers.upsert(Job(id: v.key, kind: .sign, title: v.title, iconURL: icon, stage: .waiting)) }
            transfers.download(url, key: variants[0].key, title: variants[0].title, icon: icon)
        }
    }

    /// التنزيل خلص وكان ينتظر التوقيع
    private func continuePrep(_ prep: Prep, file: URL) {
        signVariants(prep.variants, file: file, deleteFile: true, cert: prep.cert, icon: prep.icon,
                     bundleID: prep.bundleID, localID: prep.localID, install: prep.install)
    }

    private func signVariants(_ variants: [Variant], file: URL, deleteFile: Bool, cert: Certificate, icon: URL?,
                              bundleID: String, localID: UUID?, install: Bool) {
        let (p12, prof) = certFiles(cert)
        let password = Keychain.get(cert.id.uuidString)
        for v in variants {
            signingCert[v.key] = cert.id
            pendingSigns.removeAll { $0.variant.key == v.key }
            pendingSigns.append(PendingSign(variant: v, source: file.path, deleteSource: deleteFile, certID: cert.id,
                                            icon: icon, bundleID: bundleID, localID: localID, install: install))
        }
        let team = cert.appIDPrefix
        for v in variants {
            var j = Job(id: v.key, kind: .sign, title: v.title, iconURL: icon, stage: .signing)
            j.signingNote = "بالانتظار…"
            transfers.upsert(j)
        }
        let bg = BackgroundTime.begin("sign")
        Task {
            defer { BackgroundTime.end(bg) }
            var failedTitles: [String: String] = [:]   // مفتاح → رسالة الخطأ
            for var v in variants {
                do {
                    let key = v.key
                    // نفس التطبيق مثبت من شهادة ثانية؟ iOS راح يرفض — نوقّعه كنسخة منفصلة من البداية
                    let target = v.options.bundleID.isEmpty ? bundleID : v.options.bundleID
                    if install, !v.options.adhoc, await Task.detached(priority: .utility, operation: { DeviceApps.conflicts(target, ourTeam: team) }).value {
                        var o = v.options; o.bundleID = DeviceApps.duplicateID(for: target)
                        v = Variant(key: v.key, title: v.title, options: o)
                    }
                    let signed = try await OnDeviceSigner.sign(
                        ipa: file, p12: p12, profile: prof, password: password,
                        options: v.options, originalBundle: bundleID
                    ) { note in
                        DispatchQueue.main.async { self.transfers.update(key) { $0.stage = .signing; $0.signingNote = note } }
                    }
                    pendingSigns.removeAll { $0.variant.key == key }
                    finishSign(v, signed: signed, localID: localID, install: install)
                } catch {
                    pendingSigns.removeAll { $0.variant.key == v.key }
                    InstalledRegistry.shared.cancelled(key: v.key)
                    failedTitles[v.key] = error.localizedDescription
                    transfers.update(v.key) { $0.stage = .failed(error.localizedDescription) }
                    Notifier.post(title: v.title, body: error.localizedDescription)
                }
            }
            // الملف المنزّل: إذا التوقيع فشل ينحفظ بالمكتبة (توقّعه بعدين بدون تنزيل من جديد)،
            // وإذا نجح ينحذف — بس إذا ماكو توقيع ثاني ينتظره
            guard deleteFile, !pendingSigns.contains(where: { $0.source == file.path }) else { return }
            if failedTitles.isEmpty {
                try? FileManager.default.removeItem(at: file)
            } else {
                keepFailedDownload(file, failed: failedTitles)
            }
        }
    }

    /// التوقيع فشل لتطبيق منزّل: الملف ينحفظ بالمكتبة بدل ما ينمسح
    private func keepFailedDownload(_ file: URL, failed: [String: String]) {
        Task.detached(priority: .utility) {
            let info = try? IPAReader.read(file)
            await MainActor.run {
                guard let info else {
                    // الملف نفسه تالف: ما ينفع نحفظه
                    try? FileManager.default.removeItem(at: file); return
                }
                if self.library.contains(where: { $0.bundleID == info.bundleID && $0.version == info.version && !info.bundleID.isEmpty }) {
                    try? FileManager.default.removeItem(at: file)   // موجود أصلاً بالمكتبة
                } else if (try? self.addIPA(at: file, move: true, origin: "downloaded")) == nil {
                    try? FileManager.default.removeItem(at: file); return
                }
                for (key, msg) in failed {
                    self.transfers.update(key) { $0.stage = .failed(msg + " — انحفظ بالمكتبة، تكدر توقّعه بعدين بدون تنزيل") }
                }
                self.flash("انحفظ التطبيق بالمكتبة — وقّعه من هناك بعدين")
            }
        }
    }

    private func finishSign(_ v: Variant, signed: URL, localID: UUID?, install: Bool) {
        transfers.update(v.key) { $0.stage = .done; $0.progress = 1; $0.signingNote = nil; $0.signedFile = signed }
        if v.options.deleteAfter, let id = localID, let app = library.first(where: { $0.id == id }) { remove(app) }
        if install {
            if let c = certificates.first(where: { $0.id == signingCert[v.key] }) {
                let (p12, prof) = certFiles(c)
                InstallCenter.shared.setRetry(v.key, .init(p12: p12, profile: prof, password: Keychain.get(c.id.uuidString),
                                                           team: v.options.adhoc ? "" : c.appIDPrefix,
                                                           rmProvision: v.options.rmProvision, adhoc: v.options.adhoc))
            }
            InstallCenter.shared.installOrNotify(key: v.key, title: v.title, signedIPA: signed)
            InstalledRegistry.shared.installed(key: v.key, installedID: v.options.bundleID)
        }
        signingCert[v.key] = nil
    }

    /// يحذف الملفات الموقّعة القديمة (أكثر من يوم)
    func cleanupSignedFiles() {
        let dir = OnDeviceSigner.signedDir
        let old = Date().addingTimeInterval(-86_400)
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if d < old { try? FileManager.default.removeItem(at: f) }
        }
    }

    func signCatalog(_ a: CatalogApp, cert: Certificate, options: SignOptions = SignDefaults.current, clones: Int = 0, install: Bool? = nil) {
        guard let u = a.downloadURL else { flash("رابط التطبيق غير متوفر"); return }
        sign(key: a.id, title: a.name, icon: a.iconURL, source: .remote(u), bundleID: a.bundleID, version: a.version, cert: cert, options: options, clones: clones, install: install)
    }
    func signLocal(_ a: LocalApp, cert: Certificate, options: SignOptions = SignDefaults.current, clones: Int = 0, install: Bool? = nil) {
        sign(key: a.id.uuidString, title: a.name, icon: nil, source: .local(fileURL(a)), bundleID: a.bundleID, version: a.version,
             cert: cert, options: options, clones: clones, localID: a.id, install: install)
    }

    nonisolated static func ppqID(_ bundle: String) -> String {
        var map = UserDefaults.standard.dictionary(forKey: "ppqSuffixes") as? [String: String] ?? [:]
        if let s = map[bundle] { return bundle + "." + s }
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        let s = String((0..<5).map { _ in chars.randomElement()! })
        map[bundle] = s
        UserDefaults.standard.set(map, forKey: "ppqSuffixes")
        return bundle + "." + s
    }

    /// "تثبيت مكرر": يضيف حرفين/رقمين عشوائيين للمعرّف حتى تنثبت النسخة جنب الأصلية
    nonisolated static func duplicateID(_ bundle: String) -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        return bundle + String((0..<2).map { _ in chars.randomElement()! })
    }

}
