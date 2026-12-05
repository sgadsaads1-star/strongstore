import CryptoKit
import SwiftUI

// MARK: - تحديث المتجر من داخل المتجر
//
// المالك يرفع IPA الجديد (غير موقّع) وملف version.json الموقّع على الموقع.
// المتجر يشوف الملف، يتأكد من التوقيع (Ed25519) ومن بصمة الملف (SHA-256)،
// ينزّله، ويوقّعه على الجهاز بنفس الشهادة اللي موقّع بيها المتجر نفسه وبنفس المعرّف،
// فيتثبت فوق النسخة القديمة (يبقى كل شي: المكتبة، الشهادات، الإعدادات).
//
// نفس صيغة tools/update_sign.py (مشتركة ويا النسخة المصغّرة):
//   { "payload": base64(JSON), "signature": base64(Ed25519(payload)) }
//   payload: {"bundleID","version","build","url","size","sha256","notes","minIOS","issued"}
//
// بدون التوقيع: أي واحد يسيطر على الموقع يكدر يدز "تحديث" لكل المستخدمين — فالتوقيع ضروري.

enum SelfUpdateConfig {
    static let url = URL(string: "https://strongstore-update.pages.dev/version.json")!
    /// المفتاح العام (32 بايت base64) من: python3 tools/update_sign.py keygen <مجلد>
    /// المفتاح الخاص يبقى عند المالك بس. لحد ما يتبدل هذا، المتجر ما يعرض أي تحديث.
    static let publicKey = "sbFyEL2wCrvfABHpy9iAfvmNUzAI1tEvq7huZbARgsw="
    /// معرّف ملف IPA المرفوع (المتجر نفسه ممكن يكون مثبت بمعرّف ثاني إذا بوت الشهادات غيّره)
    static let expectedBundleID = "com.ipastrong.sign"

    static var feedURL: URL {
        #if DEBUG
        if let s = UserDefaults.standard.string(forKey: "selfUpdateURL"), let u = URL(string: s) { return u }
        #endif
        return url
    }
    static var key: String {
        #if DEBUG
        if let s = UserDefaults.standard.string(forKey: "selfUpdateKey"), !s.isEmpty { return s }
        #endif
        return publicKey
    }
}

struct SelfUpdateInfo: Codable, Equatable {
    let bundleID: String
    let version: String
    let build: Int
    let url: String
    let size: Int64
    let sha256: String
    let notes: String?
    let minIOS: String?
    let issued: Int
}

enum SelfUpdateVerifier {
    private struct Envelope: Decodable { let payload: String; let signature: String }

    static func verify(_ data: Data, publicKey: String) throws -> SelfUpdateInfo {
        let env = try JSONDecoder().decode(Envelope.self, from: data)
        guard let payload = Data(base64Encoded: env.payload), let sig = Data(base64Encoded: env.signature),
              let keyData = Data(base64Encoded: publicKey) else { throw AppError.message("ملف التحديث غير صالح") }
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: keyData)
        guard key.isValidSignature(sig, for: payload) else { throw AppError.message("توقيع ملف التحديث غير صحيح") }
        let info = try JSONDecoder().decode(SelfUpdateInfo.self, from: payload)
        guard info.bundleID == SelfUpdateConfig.expectedBundleID else { throw AppError.message("ملف التحديث لتطبيق ثاني") }
        guard info.url.lowercased().hasPrefix("https://"), URL(string: info.url) != nil else { throw AppError.message("رابط التحديث غير آمن") }
        return info
    }

    /// حجم الملف وبصمته لازم يطابقون اللي بالملف الموقّع (يقرا بقطع، بدون ما يحمّل 100 م.ب بالذاكرة)
    static func checkFile(_ file: URL, _ info: SelfUpdateInfo) throws {
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? NSNumber)?.int64Value ?? -1
        guard size == info.size else { throw AppError.message("حجم ملف التحديث غير مطابق — حاول مرة ثانية") }
        let h = try FileHandle(forReadingFrom: file)
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try h.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard hex == info.sha256.lowercased() else { throw AppError.message("ملف التحديث تالف أو متغيّر — حاول مرة ثانية") }
    }
}

@MainActor
final class SelfUpdater: ObservableObject {
    static let shared = SelfUpdater()
    static let jobKey = "strongstore-self-update"

    @Published private(set) var available: SelfUpdateInfo?
    @Published private(set) var busy = false
    @Published private(set) var lastError: String?
    @Published private(set) var checking = false
    /// صار تحديث من آخر فتحة (يبين رسالة "تحدّث المتجر")
    @Published var justUpdatedTo: String?

    private weak var model: AppModel?
    private let pendingKey = "selfUpdatePending"
    private let lastBuildKey = "selfUpdateLastBuild"

    static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    static var currentBuild: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0 }
    static var isConfigured: Bool { !SelfUpdateConfig.key.hasPrefix("REPLACE") }

    private init() {
        let d = UserDefaults.standard
        let last = d.integer(forKey: lastBuildKey)
        if last > 0, Self.currentBuild > last { justUpdatedTo = Self.currentVersion }
        d.set(Self.currentBuild, forKey: lastBuildKey)
        if justUpdatedTo != nil { d.removeObject(forKey: pendingKey) }
    }

    private var waitingFile: URL?
    func attach(_ m: AppModel) {
        model = m
        if let f = waitingFile { waitingFile = nil; downloaded(f) }
    }

    /// يشوف إذا أكو نسخة أحدث (بصمت: أي خطأ = ماكو تحديث)
    func check(userInitiated: Bool = false) async {
        guard Self.isConfigured, !checking else {
            if userInitiated, !Self.isConfigured { lastError = "تحديث المتجر من داخله غير مفعّل بهاي النسخة" }
            return
        }
        checking = true; defer { checking = false }
        do {
            var req = URLRequest(url: SelfUpdateConfig.feedURL)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 20
            // محاولة ثانية إذا النت تأخر بأول طلب
            let fetched: (Data, URLResponse)
            do { fetched = try await URLSession.shared.data(for: req) }
            catch is URLError {
                try await Task.sleep(nanoseconds: 3_000_000_000)
                fetched = try await URLSession.shared.data(for: req)
            }
            let (data, resp) = fetched
            guard (resp as? HTTPURLResponse)?.statusCode ?? 200 < 400 else { throw AppError.message("ما وصل ملف التحديث") }
            let info = try SelfUpdateVerifier.verify(data, publicKey: SelfUpdateConfig.key)
            let supported = info.minIOS.map { UIDevice.current.systemVersion.compare($0, options: .numeric) != .orderedAscending } ?? true
            available = info.build > Self.currentBuild && supported ? info : nil
            if userInitiated { lastError = available == nil ? "عندك آخر إصدار ✓" : nil }
            #if DEBUG
            NSLog("[selfupdate] build %d vs %d -> %@", info.build, Self.currentBuild, available != nil ? "yes" : "no")
            #endif
        } catch {
            #if DEBUG
            NSLog("[selfupdate] error: %@", String(describing: error))
            #endif
            available = nil
            if userInitiated { lastError = error.localizedDescription }
        }
    }

    /// الشهادة اللي موقّع بيها المتجر نفسه: لازم نفس الفريق حتى iOS يقبل التحديث فوق النسخة القديمة
    private func signingCertificate(_ m: AppModel) throws -> Certificate {
        let usable = m.certificates.filter(\.isUsable)
        let embedded = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        if let embedded, let data = try? Data(contentsOf: embedded), let p = try? ProvisionParser.parse(data), !p.appIDPrefix.isEmpty {
            if let c = usable.first(where: { $0.id == m.defaultCertID && $0.appIDPrefix == p.appIDPrefix })
                ?? usable.first(where: { $0.appIDPrefix == p.appIDPrefix }) { return c }
            throw AppError.message("الشهادة اللي موقّع بيها المتجر مو موجودة بالشهادات (أو منتهية). ضيفها من المكتبة ← الشهادات وحاول مرة ثانية.")
        }
        // بدون بروفايل (TrollStore أو المحاكي): الشهادة الافتراضية
        guard let c = m.defaultCertificate else { throw AppError.message("ضيف شهادة أول حتى يتحدث المتجر") }
        return c
    }

    func start() {
        guard let m = model, let info = available, !busy else { return }
        lastError = nil
        do { _ = try signingCertificate(m) } catch { lastError = error.localizedDescription; return }
        guard let url = URL(string: info.url) else { return }
        busy = true
        UserDefaults.standard.set(try? JSONEncoder().encode(info), forKey: pendingKey)
        m.transfers.download(url, key: Self.jobKey, title: "تحديث StrongStore \(info.version)", icon: nil)
    }

    /// التنزيل خلص (حتى لو التطبيق جان مسدود وانفتح): تحقق ← توقيع ← تثبيت
    func downloaded(_ file: URL) {
        guard let m = model else { waitingFile = file; return }
        guard let d = UserDefaults.standard.data(forKey: pendingKey), let info = try? JSONDecoder().decode(SelfUpdateInfo.self, from: d) else {
            try? FileManager.default.removeItem(at: file); busy = false; return
        }
        busy = true
        let key = Self.jobKey
        let transfers = m.transfers
        transfers.update(key) { $0.stage = .signing; $0.signingNote = "جارٍ التحقق من الملف…" }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try SelfUpdateVerifier.checkFile(file, info) }.value
                let cert = try signingCertificate(m)
                let (p12, prof) = m.certFiles(cert)
                var o = SignOptions()
                // نفس معرّف واسم المتجر المثبت حالياً، حتى يتحدث بمكانه
                if let b = Bundle.main.bundleIdentifier, b != info.bundleID { o.bundleID = b }
                if let n = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, n != "StrongStore" { o.name = n }
                let signed = try await OnDeviceSigner.sign(ipa: file, p12: p12, profile: prof, password: Keychain.get(cert.id.uuidString),
                                                           options: o, originalBundle: info.bundleID) { note in
                    DispatchQueue.main.async { transfers.update(key) { $0.stage = .signing; $0.signingNote = note } }
                }
                try? FileManager.default.removeItem(at: file)
                transfers.update(key) { $0.stage = .done; $0.progress = 1; $0.signingNote = nil; $0.signedFile = signed }
                busy = false
                // بدون إعادة محاولة كنسخة منفصلة: ما نريد متجرين
                InstallCenter.shared.installOrNotify(key: key, title: "تحديث StrongStore", signedIPA: signed)
            } catch {
                try? FileManager.default.removeItem(at: file)
                UserDefaults.standard.removeObject(forKey: pendingKey)
                busy = false
                lastError = error.localizedDescription
                transfers.update(key) { $0.stage = .failed(error.localizedDescription) }
            }
        }
    }

    func cancel() {
        model?.transfers.cancel(Self.jobKey)
        UserDefaults.standard.removeObject(forKey: pendingKey)
        busy = false
    }
}

// MARK: - الواجهة

/// بطاقة "تحديث متوفر" بأعلى صفحة اليوم
struct SelfUpdateCard: View {
    @ObservedObject private var updater = SelfUpdater.shared
    @EnvironmentObject var transfers: TransferCenter

    var body: some View {
        if let info = updater.available {
            let job = transfers.job(SelfUpdater.jobKey)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image("Brand").resizable().scaledToFill().frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("تحديث جديد للمتجر").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.ink)
                        Text("الإصدار \(info.version) · عندك \(SelfUpdater.currentVersion)").font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
                    }
                    Spacer(minLength: 6)
                    if updater.busy || job?.isRunning == true || job?.isInstalling == true {
                        ProgressView().tint(Theme.accent)
                    } else {
                        Button("تحديث") { updater.start() }
                            .font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 18).padding(.vertical, 7)
                            .background(Theme.accent, in: Capsule())
                    }
                }
                if let n = info.notes, !n.isEmpty {
                    Text(n).font(.system(size: 13)).foregroundStyle(Theme.ink2).lineLimit(4)
                }
                if let job, job.isRunning || job.isInstalling {
                    Text(job.label).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.accent)
                } else if let e = updater.lastError {
                    Text(e).font(.system(size: 12.5)).foregroundStyle(Theme.danger)
                }
            }
            .padding(14)
            .card(radius: 20)
            .padding(.horizontal, 20)
            .accessibilityIdentifier("selfUpdateCard")
        }
    }
}

/// صفحة "تحديث متوفر" تطلع أول ما يفتح المتجر
struct SelfUpdateSheet: View {
    @ObservedObject private var updater = SelfUpdater.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image("Brand").resizable().scaledToFill().frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: 14, y: 8)
                    .padding(.top, 24)
                Text("تحديث جديد لـ StrongStore").font(Theme.display(24, .heavy)).foregroundStyle(Theme.ink)
                if let info = updater.available {
                    Text("الإصدار \(info.version)  ·  عندك \(SelfUpdater.currentVersion)")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink3)
                    if let n = info.notes, !n.isEmpty {
                        ScrollView { Text(n).font(.system(size: 15)).foregroundStyle(Theme.ink2).frame(maxWidth: .infinity, alignment: .leading) }
                            .frame(maxHeight: 220)
                            .padding(14).card(radius: 18)
                    }
                    Text("مكتبتك وشهاداتك وإعداداتك تبقى مثل ما هي.")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
                }
                Spacer()
                Button {
                    updater.start()
                    if updater.lastError == nil { dismiss() }
                } label: { Text("تثبيت التحديث") }
                    .buttonStyle(InkButtonStyle(color: Theme.accent, foreground: .white))
                    .disabled(updater.busy)
                if let e = updater.lastError { Text(e).font(.system(size: 13)).foregroundStyle(Theme.danger).multilineTextAlignment(.center) }
                Button("لاحقاً") { dismiss() }.foregroundStyle(Theme.ink3).padding(.bottom, 8)
            }
            .padding(.horizontal, 24)
            .background(Theme.paper.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.large])
    }
}

/// الإعدادات ← تحديث المتجر
struct SelfUpdateSection: View {
    @ObservedObject private var updater = SelfUpdater.shared
    var body: some View {
        Section("تحديث المتجر") {
            HStack {
                Text("الإصدار الحالي")
                Spacer()
                Text("\(SelfUpdater.currentVersion) (\(SelfUpdater.currentBuild))").foregroundStyle(Theme.ink3)
            }
            if let info = updater.available {
                Button { updater.start() } label: {
                    HStack { Text("تثبيت الإصدار \(info.version)"); Spacer(); if updater.busy { ProgressView() } }
                }
                .disabled(updater.busy)
            } else {
                Button { Task { await updater.check(userInitiated: true) } } label: {
                    HStack { Text("البحث عن تحديث"); Spacer(); if updater.checking { ProgressView() } }
                }
            }
            if let e = updater.lastError { Text(e).font(.system(size: 13)).foregroundStyle(e.hasSuffix("✓") ? Theme.ok : Theme.danger) }
        }
    }
}
