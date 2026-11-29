import SwiftUI
import UIKit

/// حالة عملية توقيع/تنزيل ظاهرة بالواجهة
struct Job: Identifiable, Equatable {
    enum Stage: Equatable { case downloading, uploading, signing, done, failed(String) }
    let id: String
    var title: String
    var iconURL: URL?
    var stage: Stage
    var progress: Double = 0
    var installURL: URL?

    var label: String {
        switch stage {
        case .downloading: return "جارٍ التنزيل…"
        case .uploading: return "جارٍ الرفع للسيرفر…"
        case .signing: return "جارٍ التوقيع…"
        case .done: return installURL == nil ? "تمت الإضافة للمكتبة" : "تم التوقيع — جاهز للتثبيت"
        case .failed(let m): return m
        }
    }
    var isRunning: Bool { [.downloading, .uploading, .signing].contains(stage) }
}

@MainActor
final class AppModel: ObservableObject {
    static let defaultSource = "https://raw.githubusercontent.com/sgad73055-code/ipastrong/main/ipastrong.json"
    static let defaultServer = "https://ipastrong-3.onrender.com"

    // السورس
    @Published var catalog: [CatalogApp] = []
    @Published var loading = false
    @Published var loadError: String?
    @Published var lastUpdated: Date?

    // المكتبة والشهادات
    @Published var library: [LocalApp] = []
    @Published var certificates: [Certificate] = []
    @Published var jobs: [Job] = []
    @Published var toast: String?
    @Published var pendingCertFiles: [URL] = []

    // الإعدادات
    @Published var sources: [String] { didSet { UserDefaults.standard.set(sources, forKey: "sources") } }
    @Published var server: String { didSet { UserDefaults.standard.set(server, forKey: "server") } }
    @Published var defaultCertID: UUID? { didSet { UserDefaults.standard.set(defaultCertID?.uuidString, forKey: "defaultCert") } }
    @Published var autoInstall: Bool { didSet { UserDefaults.standard.set(autoInstall, forKey: "autoInstall") } }

    let docs: URL
    private var appsDir: URL { docs.appendingPathComponent("Apps", isDirectory: true) }
    private var certsDir: URL { docs.appendingPathComponent("Certificates", isDirectory: true) }
    private var iconsDir: URL { docs.appendingPathComponent("Icons", isDirectory: true) }

    init() {
        docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let d = UserDefaults.standard
        sources = (d.stringArray(forKey: "sources") ?? []).isEmpty ? [Self.defaultSource] : d.stringArray(forKey: "sources")!
        server = d.string(forKey: "server") ?? Self.defaultServer
        defaultCertID = d.string(forKey: "defaultCert").flatMap(UUID.init(uuidString:))
        autoInstall = d.object(forKey: "autoInstall") as? Bool ?? true
        for dir in [appsDir, certsDir, iconsDir] { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        library = load("library.json") ?? []
        certificates = load("certificates.json") ?? []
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
        var all: [CatalogApp] = []
        var failed = 0
        for s in sources {
            guard let url = URL(string: s) else { failed += 1; continue }
            do {
                var req = URLRequest(url: url); req.cachePolicy = .reloadIgnoringLocalCacheData; req.timeoutInterval = 60
                let (data, _) = try await URLSession.shared.data(for: req)
                let offset = all.count
                let parsed: [CatalogApp] = try await Task.detached(priority: .userInitiated) {
                    let obj = try JSONSerialization.jsonObject(with: data)
                    let list = (obj as? [[String: Any]]) ?? ((obj as? [String: Any])?["apps"] as? [[String: Any]]) ?? []
                    return list.enumerated().compactMap { CatalogApp(json: $0.element, index: offset + $0.offset) }
                }.value
                all += parsed
            } catch { failed += 1 }
        }
        if all.isEmpty { loadError = "ما كدرنا نحمّل السورس. تأكد من الاتصال وحاول مرة ثانية." }
        else { catalog = all; lastUpdated = Date() }
        if failed > 0, !all.isEmpty { flash("تعذّر تحميل \(failed) من السورسات") }
    }

    func apps(in c: AppCategory) -> [CatalogApp] { catalog.filter { $0.category == c } }
    var nonGames: [CatalogApp] { catalog.filter { $0.category != .games } }
    func recent(_ list: [CatalogApp], _ n: Int) -> [CatalogApp] {
        Array(list.filter { $0.date != nil }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }.prefix(n))
    }
    func featured(_ list: [CatalogApp], keys: [String], _ n: Int) -> [CatalogApp] {
        var out: [CatalogApp] = []; var used = Set<String>()
        for k in keys where out.count < n {
            if let a = list.filter({ !used.contains($0.id) && $0.searchKey.contains(k) && $0.iconURL != nil })
                .max(by: { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }) { out.append(a); used.insert(a.id) }
        }
        for a in list where out.count < n && !used.contains(a.id) && a.iconURL != nil { out.append(a); used.insert(a.id) }
        return out
    }
    func search(_ q: String) -> [CatalogApp] {
        let n = SearchNormalizer.normalize(q.trimmingCharacters(in: .whitespaces))
        guard !n.isEmpty else { return [] }
        return catalog.filter { $0.searchKey.contains(n) }
            .sorted { a, b in
                let ra = a.searchKey.hasPrefix(n) ? 0 : 1, rb = b.searchKey.hasPrefix(n) ? 0 : 1
                return ra != rb ? ra < rb : a.index < b.index
            }
    }

    // MARK: المكتبة
    func fileURL(_ app: LocalApp) -> URL { appsDir.appendingPathComponent(app.fileName) }
    func iconImage(_ app: LocalApp) -> UIImage? { app.iconFile.flatMap { UIImage(contentsOfFile: iconsDir.appendingPathComponent($0).path) } }
    func isInLibrary(_ a: CatalogApp) -> Bool { library.contains { $0.bundleID == a.bundleID && $0.version == a.version && !a.bundleID.isEmpty } }

    /// يضيف ملف IPA (من الملفات أو بعد التنزيل) للمكتبة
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

    func download(_ url: URL, title: String, icon: URL?, key: String) {
        guard !jobs.contains(where: { $0.id == key && $0.isRunning }) else { return }
        upsert(Job(id: key, title: title, iconURL: icon, stage: .downloading))
        Task {
            do {
                let tmp = try await Transfer().download(url) { [weak self] p in self?.update(key) { $0.progress = p } }
                let added = try addIPA(at: tmp, move: true, origin: "downloaded")
                update(key) { $0.stage = .done; $0.progress = 1 }
                flash("\(added.name) صار بالمكتبة")
                dismissLater(key)
            } catch {
                update(key) { $0.stage = .failed("فشل التنزيل: \(error.localizedDescription)") }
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
    var defaultCertificate: Certificate? { certificates.first { $0.id == defaultCertID } ?? certificates.first { !$0.isExpired } }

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
    }
    func removeCertificate(_ c: Certificate) {
        try? FileManager.default.removeItem(at: certsDir.appendingPathComponent(c.p12File))
        try? FileManager.default.removeItem(at: certsDir.appendingPathComponent(c.profileFile))
        Keychain.delete(c.id.uuidString)
        certificates.removeAll { $0.id == c.id }
        if defaultCertID == c.id { defaultCertID = certificates.first?.id }
        save()
    }

    // MARK: التوقيع
    func sign(key: String, title: String, icon: URL?, source: SignSource, bundleID: String, version: String, cert: Certificate) {
        guard !jobs.contains(where: { $0.id == key && $0.isRunning }) else { return }
        guard !bundleID.isEmpty else { flash("Bundle ID ناقص لهذا التطبيق"); return }
        upsert(Job(id: key, title: title, iconURL: icon, stage: .uploading))
        let req = SignRequest(source: source, bundleID: bundleID, version: version, title: title,
                              p12: certsDir.appendingPathComponent(cert.p12File), profile: certsDir.appendingPathComponent(cert.profileFile),
                              password: Keychain.get(cert.id.uuidString))
        Task {
            do {
                let manifest = try await Signer.sign(req, server: server) { [weak self] p in
                    self?.update(key) { $0.progress = p; if p >= 0.999 { $0.stage = .signing } }
                }
                let install = Signer.installURL(manifest)
                update(key) { $0.stage = .done; $0.progress = 1; $0.installURL = install }
                if autoInstall, let install { _ = await UIApplication.shared.open(install) }
            } catch {
                update(key) { $0.stage = .failed(error.localizedDescription) }
            }
        }
    }
    func signCatalog(_ a: CatalogApp, cert: Certificate) {
        guard let u = a.downloadURL else { flash("رابط التطبيق غير متوفر"); return }
        sign(key: a.id, title: a.name, icon: a.iconURL, source: .remote(u), bundleID: a.bundleID, version: a.version, cert: cert)
    }
    func signLocal(_ a: LocalApp, cert: Certificate) {
        sign(key: a.id.uuidString, title: a.name, icon: nil, source: .local(fileURL(a)), bundleID: a.bundleID, version: a.version, cert: cert)
    }

    // MARK: المهام
    func job(_ key: String) -> Job? { jobs.first { $0.id == key } }
    private func upsert(_ j: Job) { if let i = jobs.firstIndex(where: { $0.id == j.id }) { jobs[i] = j } else { jobs.insert(j, at: 0) } }
    private func update(_ key: String, _ f: (inout Job) -> Void) { if let i = jobs.firstIndex(where: { $0.id == key }) { f(&jobs[i]) } }
    func dismissJob(_ key: String) { jobs.removeAll { $0.id == key } }
    private func dismissLater(_ key: String) {
        Task { try? await Task.sleep(nanoseconds: 4_000_000_000); if job(key)?.stage == .done && job(key)?.installURL == nil { dismissJob(key) } }
    }

    func checkServer() async -> Bool {
        guard let u = URL(string: server)?.appendingPathComponent("healthz") else { return false }
        var r = URLRequest(url: u); r.timeoutInterval = 60
        guard let (_, resp) = try? await URLSession.shared.data(for: r) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }
}
