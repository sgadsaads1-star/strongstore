import Foundation
import UIKit
import ZIPFoundation
import Zsign

/// محرك التوقيع على الجهاز (zsign — رخصة MIT).
/// الملف والشهادة وكلمة السر ما يطلعون من الآيفون: فك IPA ← التعديلات ← التوقيع ← ضغط IPA موقّع.
enum OnDeviceSigner {
    /// zsign يستخدم حالة عامة داخلية، فالتوقيع يمشي واحد ورا الثاني.
    private static let queue = DispatchQueue(label: "com.ipastrong.sign.zsign", qos: .userInitiated)

    static var signedDir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Signed", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// يوقّع ملف IPA ويرجّع مسار IPA الموقّع النهائي.
    static func sign(ipa src: URL, p12: URL, profile: URL, password: String,
                     options o: SignOptions, originalBundle: String,
                     stage: @escaping (String) -> Void) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                do { cont.resume(returning: try run(src, p12, profile, password, o, originalBundle, stage)) }
                catch { cont.resume(throwing: error) }
            }
        }
    }

    private static func run(_ src: URL, _ p12: URL, _ profile: URL, _ password: String,
                            _ o: SignOptions, _ originalBundle: String, _ stage: (String) -> Void) throws -> URL {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("sign-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        stage("جارٍ فك الملف…")
        // مع فحص CRC: أي تلف بالملف ينكشف هنا بدل ما يطلع تطبيق موقّع خربان
        do { try fm.unzipItem(at: src, to: work) }
        catch { throw AppError.message("الملف تالف أو ناقص — احذفه ونزّله مرة ثانية.") }
        let payload = work.appendingPathComponent("Payload", isDirectory: true)
        guard let appName = try? fm.contentsOfDirectory(atPath: payload.path).first(where: { $0.hasSuffix(".app") }) else {
            // الفك "نجح" بس ما طلع شي = قائمة محتويات الملف تالفة
            throw AppError.message("الملف تالف أو ناقص (ما بيه تطبيق) — احذفه ونزّله مرة ثانية.")
        }
        let app = payload.appendingPathComponent(appName, isDirectory: true)

        stage("جارٍ تجهيز التطبيق…")
        try IPAPatcher.apply(to: app, options: o, originalBundle: originalBundle)
        if let icon = o.icon { try replaceIcon(in: app, with: icon) }
        if !o.injections.isEmpty { try inject(o.injections, into: app, weak: o.weak) }

        stage("جارٍ التوقيع…")
        var ok = false
        var started = false
        // نلتقط سجل zsign حتى نعرض السبب الحقيقي إذا فشل (بدل رسالة عامة)
        let log = captureStdout {
            started = Zsign.sign(appPath: app.path, provisionPath: profile.path, p12Path: p12.path,
                                 p12Password: password, adhoc: o.adhoc, removeProvision: o.rmProvision) { ok = $0 }
        }
        guard started, ok else { throw AppError.message(explain(log)) }

        stage("جارٍ إنشاء الملف الموقّع…")
        let out = signedDir.appendingPathComponent(UUID().uuidString + ".ipa")
        // معلومات التطبيق من الحزمة الموقّعة النهائية (تُستخدم بالـ manifest)
        try SignedIPAReader.write(appFolder: app, nextTo: out)
        // افتراضياً بدون ضغط: أسرع بكثير على الجهاز، وiOS يثبّته عادي (الإعدادات ← الأرشفة)
        let method: CompressionMethod = ArchiveSettings.compress ? .deflate : .none
        do { try fm.zipItem(at: payload, to: out, shouldKeepParent: true, compressionMethod: method) }
        catch {
            try? fm.removeItem(at: out); try? fm.removeItem(at: SignedIPAReader.sidecar(for: out))
            throw AppError.message("تعذّر إنشاء الملف الموقّع.")
        }
        return out
    }

    // MARK: سبب الفشل من سجل zsign

    /// يحوّل رسالة zsign لسبب واضح بالعربي
    static func explain(_ log: String) -> String {
        let lines = log.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let errors = lines.filter { $0.hasPrefix(">>>") && ($0.contains("Can't") || $0.contains("Failed") || $0.contains("failed") || $0.contains("Invalid") || $0.contains("error") || $0.contains("Error")) }
        let text = errors.joined(separator: " ")
        if text.contains("Can't load p12") { return "فشل التوقيع: كلمة سر الشهادة غلط أو ملف p12 تالف. احذف الشهادة وضيفها من جديد." }
        if text.contains("paired certificate") { return "فشل التوقيع: ملف p12 والبروفايل مو من نفس الشهادة. احذف الشهادة وضيف الملفين الصحيحين." }
        if text.contains("provision file") || text.contains("TeamId") { return "فشل التوقيع: ملف البروفايل (mobileprovision) تالف أو ناقص." }
        if text.contains("subject common name") { return "فشل التوقيع: الشهادة ناقصة (بدون اسم). جرّب شهادة ثانية." }
        if let last = errors.last {
            let clean = last.replacingOccurrences(of: ">>>", with: "").replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
            return "فشل التوقيع: \(clean.trimmingCharacters(in: .whitespaces))"
        }
        return "فشل التوقيع. تحقّق من الشهادة وكلمة المرور."
    }

    /// يلتقط اللي ينكتب على stdout خلال body (zsign يكتب سجله هناك). التوقيع يمشي واحد ورا الثاني، فهذا آمن.
    private static func captureStdout(_ body: () -> Void) -> String {
        let pipe = Pipe()
        let lock = NSLock()
        var collected = Data()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            lock.lock()
            collected.append(d)
            if collected.count > 256 * 1024 { collected = collected.suffix(128 * 1024) }   // آخر السجل يكفي
            lock.unlock()
        }
        fflush(stdout)
        let saved = dup(STDOUT_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        body()
        fflush(stdout)
        dup2(saved, STDOUT_FILENO)
        close(saved)
        try? pipe.fileHandleForWriting.close()
        pipe.fileHandleForReading.readabilityHandler = nil
        let rest = pipe.fileHandleForReading.readDataToEndOfFile()
        lock.lock(); collected.append(rest); let out = collected; lock.unlock()
        try? pipe.fileHandleForReading.close()
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: حقن dylib

    /// ينسخ كل dylib إلى Frameworks ويضيف أمر تحميل له بالملف التنفيذي. zsign يوقّعها ويا التطبيق.
    private static func inject(_ files: [URL], into app: URL, weak: Bool) throws {
        let fm = FileManager.default
        guard let exe = executable(of: app) else { throw AppError.message("تعذّر إيجاد الملف التنفيذي للتطبيق.") }
        let frameworks = app.appendingPathComponent("Frameworks", isDirectory: true)
        try? fm.createDirectory(at: frameworks, withIntermediateDirectories: true)
        for f in files {
            guard f.pathExtension.lowercased() == "dylib" else {
                throw AppError.message("حقن ملفات deb غير مدعوم بالتوقيع على الجهاز. استخدم ملف dylib.")
            }
            let s = f.startAccessingSecurityScopedResource(); defer { if s { f.stopAccessingSecurityScopedResource() } }
            let dest = frameworks.appendingPathComponent(f.lastPathComponent)
            try? fm.removeItem(at: dest)
            try fm.copyItem(at: f, to: dest)
            let load = "@executable_path/Frameworks/\(f.lastPathComponent)"
            if Zsign.listDylibs(appExecutable: exe.path).contains(load) { continue }
            guard Zsign.injectDyLib(appExecutable: exe.path, with: load, weak: weak) else {
                throw AppError.message("تعذّر حقن \(f.lastPathComponent).")
            }
        }
    }

    private static func executable(of app: URL) -> URL? {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Info.plist")),
              let d = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let name = d["CFBundleExecutable"] as? String else { return nil }
        return app.appendingPathComponent(name)
    }

    // MARK: الأيقونة

    /// يكتب أيقونة جديدة كملفات PNG ويخلي Info.plist يشير لها بدل Assets.car.
    private static func replaceIcon(in app: URL, with icon: URL) throws {
        guard let image = UIImage(contentsOfFile: icon.path) else { throw AppError.message("صورة الأيقونة غير صالحة.") }
        func png(_ side: CGFloat) -> Data? {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
            return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).pngData { _ in
                image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
            }
        }
        let files: [(String, CGFloat)] = [("StrongIcon60x60@2x.png", 120), ("StrongIcon60x60@3x.png", 180), ("StrongIcon76x76@2x~ipad.png", 152)]
        for (name, side) in files {
            guard let d = png(side) else { throw AppError.message("تعذّر تجهيز الأيقونة.") }
            try d.write(to: app.appendingPathComponent(name))
        }
        try IPAPatcher.editPlist(app.appendingPathComponent("Info.plist")) { d in
            d.removeValue(forKey: "CFBundleIconName")
            d["CFBundleIcons"] = ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["StrongIcon60x60"]]]
            d["CFBundleIcons~ipad"] = ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["StrongIcon60x60", "StrongIcon76x76"]]]
        }
    }

    // MARK: فحص الشهادة على الجهاز

    /// يفتح p12 بـ OpenSSL (نفس محرك التوقيع). يرجّع رسالة خطأ إذا ما انفتح، أو nil إذا سليم.
    /// zsign يتحقق من الملف قبل أي اتصال بالشبكة ويرد فوراً بالخطأ، فهذا الفحص ما يحتاج إنترنت.
    static func p12LoadError(p12: Data, profile: Data, password: String) -> String? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("p12check-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pf = dir.appendingPathComponent("c.p12"), mf = dir.appendingPathComponent("p.mobileprovision")
        guard (try? p12.write(to: pf)) != nil, (try? profile.write(to: mf)) != nil else { return "تعذّرت قراءة ملفات الشهادة." }
        var loadError: String?
        var synchronous = true
        Zsign.checkRevokage(provisionPath: mf.path, p12Path: pf.path, p12Password: password) { status, _, err in
            // أخطاء فتح الملف ترجع فوراً (قبل الشبكة). بعدها فحص OCSP عبر الإنترنت — ما نحتاج نتيجته هنا
            guard synchronous, status == 2, let err else { return }
            if err.contains("Unable to initialize certificate") || err.contains("Error loading certificate") || err.contains("missing") {
                loadError = err
            }
        }
        synchronous = false
        guard loadError != nil else { return nil }
        return "تعذّر فتح ملف p12 — تأكد من كلمة المرور، أو إن الملف مو تالف."
    }

    /// OCSP مباشرة من الآيفون إلى Apple. الشهادة ما تنرسل لأي سيرفر ثاني.
    static func checkRevocation(p12: URL, profile: URL, password: String) async -> String {
        await withCheckedContinuation { cont in
            Zsign.checkRevokage(provisionPath: profile.path, p12Path: p12.path, p12Password: password) { status, _, _ in
                switch status {
                case 0: cont.resume(returning: "valid")
                case 1: cont.resume(returning: "revoked")
                default: cont.resume(returning: "unknown")
                }
            }
        }
    }
}
