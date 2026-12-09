import Foundation
import Network
import UIKit

// MARK: - التثبيت Semi-Local (الطريقة الوحيدة)
//
// IPA الموقّع يبقى على الآيفون ويُرسل لـ iOS من http://127.0.0.1:<PORT>/<SESSION_UUID>.ipa
// المنفذ 8080 أولاً، وإذا مشغول (تطبيق توقيع ثاني أو خادم قديم ما تسكّر) ناخذ منفذ ثاني فاضي.
// الاعتماد الخارجي الوحيد هو مولّد الـ manifest: سيرفر IPA Strong (ipastrong.pages.dev/genPlist)
// وإذا ما متوفر، البديل api.palera.in/genPlist.
// ويستلم فقط: اسم التطبيق، المعرّف، الإصدار، والرابط المحلي — أبداً ما يستلم IPA أو p12 أو البروفايل.

struct SemiLocalInstallLinks {
    static let host = "127.0.0.1"
    /// المنافذ بالترتيب. 0 = أي منفذ فاضي يختاره النظام
    static let ports: [UInt16] = [8080, 8081, 8082, 8090, 9080, 0]
    /// مولّدات الـ manifest بالترتيب: سيرفرنا أولاً، وبعده البديل
    static let manifestHosts = ["ipastrong.pages.dev", "api.palera.in"]

    let packageURL: URL
    let manifestURL: URL
    let installURL: URL
    var pageURL: URL { URL(string: "http://\(Self.host):\(port)/install?session=\(sessionID.uuidString)")! }
    let sessionID: UUID
    let port: Int

    init(sessionID: UUID, port: Int, bundleID: String, appName: String, bundleVersion: String, manifestHost: String) throws {
        self.sessionID = sessionID
        self.port = port
        var payload = URLComponents()
        payload.scheme = "http"
        payload.host = Self.host
        payload.port = port
        payload.path = "/\(sessionID.uuidString).ipa"
        guard let packageURL = payload.url else { throw InstallError.invalidURL }

        var manifest = URLComponents()
        manifest.scheme = "https"
        manifest.host = manifestHost
        manifest.path = "/genPlist"
        manifest.queryItems = [
            URLQueryItem(name: "bundleid", value: bundleID),
            URLQueryItem(name: "name", value: appName),
            URLQueryItem(name: "version", value: bundleVersion),
            URLQueryItem(name: "fetchurl", value: packageURL.absoluteString)
        ]
        // "+" حرفياً يتقرا مسافة عند بعض السيرفرات
        manifest.percentEncodedQuery = manifest.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let manifestURL = manifest.url,
              let encoded = manifestURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let installURL = URL(string: "itms-services://?action=download-manifest&url=\(encoded)")
        else { throw InstallError.invalidURL }

        self.packageURL = packageURL
        self.manifestURL = manifestURL
        self.installURL = installURL
    }
}

enum InstallError: LocalizedError {
    case missingFile, portUnavailable(String), serverUnreachable, manifestUnavailable(String), invalidURL, timedOut, badIPA(String)
    var errorDescription: String? {
        switch self {
        case .missingFile: return "الملف الموقّع غير موجود على الجهاز. وقّع التطبيق مرة ثانية."
        case .portUnavailable(let d): return "تعذّر تشغيل الخادم المحلي للتثبيت (\(d)). سكّر التطبيق من الخلفية وافتحه وحاول مرة ثانية."
        case .serverUnreachable: return "الخادم المحلي ما يستجيب. حاول مرة ثانية."
        case .manifestUnavailable(let d): return "تعذّر الوصول لخدمة التثبيت: \(d). تأكد من الإنترنت وحاول مرة ثانية."
        case .invalidURL: return "تعذّر إنشاء رابط التثبيت."
        case .timedOut: return "iOS ما طلب الملف. وافق على نافذة التثبيت وحاول مرة ثانية."
        case .badIPA(let d): return d
        }
    }
}

// MARK: - معلومات التطبيق من الملف الموقّع النهائي

struct SignedAppInfo { var name: String; var bundleID: String; var version: String }

enum SignedIPAReader {
    /// ملف المعلومات اللي يكتبه OnDeviceSigner جنب IPA الموقّع (من Info.plist النهائي بعد التوقيع)
    static func sidecar(for ipa: URL) -> URL { ipa.deletingPathExtension().appendingPathExtension("json") }

    static func write(appFolder: URL, nextTo ipa: URL) throws {
        guard let data = try? Data(contentsOf: appFolder.appendingPathComponent("Info.plist")),
              let d = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = (d["CFBundleIdentifier"] as? String), !id.isEmpty
        else { throw InstallError.badIPA("تعذّرت قراءة معلومات التطبيق الموقّع.") }
        func s(_ k: String) -> String? {
            guard let v = (d[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
            return v
        }
        let info: [String: String] = [
            "name": s("CFBundleDisplayName") ?? s("CFBundleName") ?? "App",
            "bundleID": id,
            // الإصدار: CFBundleVersion أولاً، وبنفس الطريقة دائماً
            "version": s("CFBundleVersion") ?? s("CFBundleShortVersionString") ?? "1.0",
        ]
        try JSONEncoder().encode(info).write(to: sidecar(for: ipa), options: .atomic)
    }

    static func read(_ ipa: URL) throws -> SignedAppInfo {
        guard let data = try? Data(contentsOf: sidecar(for: ipa)),
              let d = try? JSONDecoder().decode([String: String].self, from: data),
              let name = d["name"], let id = d["bundleID"], let version = d["version"]
        else { throw InstallError.badIPA("معلومات الملف الموقّع ناقصة. وقّع التطبيق مرة ثانية.") }
        return SignedAppInfo(name: name, bundleID: id, version: version)
    }
}

// MARK: - الخادم المحلي (Network.framework، على 127.0.0.1 بس)

/// خادم واحد مشترك لكل جلسات التثبيت. كل جلسة إلها UUID وملف واحد مسموح يتقدّم.
final class LoopbackServer {
    static let shared = LoopbackServer()

    struct Session {
        let file: URL
        let size: Int64
        var page: String
        var onRequest: () -> Void
        var onProgress: (Double) -> Void
        var onFinished: () -> Void
        var sent: Int64 = 0
    }

    private let queue = DispatchQueue(label: "com.ipastrong.sign.loopback")
    private var listener: NWListener?
    private var sessions: [UUID: Session] = [:]
    private var latest: UUID?

    /// المنفذ اللي الخادم شغال عليه هسه
    private var port: Int = 0

    /// يشغّل الخادم إذا مو شغال ويسجّل الجلسة، ويرجّع المنفذ. يرمي خطأ إذا كل المنافذ فشلت.
    func register(_ id: UUID, session: Session) async throws -> Int {
        try await ensureListening()
        return queue.sync { sessions[id] = session; latest = id; return port }
    }

    func setPage(_ page: String, for id: UUID) {
        queue.sync { sessions[id]?.page = page }
    }

    func unregister(_ id: UUID) {
        queue.async { [self] in
            sessions[id] = nil
            if latest == id { latest = nil }
            if sessions.isEmpty { listener?.cancel(); listener = nil }
        }
    }

    private func ensureListening() async throws {
        if queue.sync(execute: { listener != nil }) { return }
        var last = "unknown"
        for p in SemiLocalInstallLinks.ports {
            do {
                let (l, actual) = try await listen(on: p)
                queue.sync { listener = l; port = actual }
                return
            } catch InstallError.portUnavailable(let d) {
                last = d
            }
        }
        throw InstallError.portUnavailable(last)
    }

    /// يحاول يفتح الخادم على منفذ واحد (0 = أي منفذ فاضي). يرجّع الخادم والمنفذ الفعلي.
    private func listen(on p: UInt16) async throws -> (NWListener, Int) {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.acceptLocalOnly = true
        params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(SemiLocalInstallLinks.host),
                                                 port: NWEndpoint.Port(rawValue: p) ?? .any)
        let l: NWListener
        do { l = try NWListener(using: params) } catch { throw InstallError.portUnavailable(error.localizedDescription) }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var done = false
            let finish: (Result<Void, Error>) -> Void = { r in
                guard !done else { return }; done = true; cont.resume(with: r)
            }
            l.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready: finish(.success(()))
                case .failed where done, .waiting where done:
                    // الخادم مات بعد ما اشتغل (مثلاً iOS سكّره بالخلفية): نسكّره ونخلي التثبيت الجاي يفتح واحد جديد
                    l.cancel()
                    if self?.listener === l { self?.listener = nil }
                case .failed(let e), .waiting(let e): l.cancel(); finish(.failure(InstallError.portUnavailable(e.localizedDescription)))
                case .cancelled: finish(.failure(InstallError.portUnavailable("cancelled")))
                default: break
                }
            }
            l.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 4) {
                guard !done else { return }   // الخادم اشتغل: لا تلغيه
                l.cancel(); finish(.failure(InstallError.portUnavailable("timeout")))
            }
        }
        let actual = Int(queue.sync { l.port?.rawValue } ?? p)
        guard actual > 0 else { l.cancel(); throw InstallError.portUnavailable("no port") }
        return (l, actual)
    }

    // MARK: الاتصالات

    private func accept(_ c: NWConnection) {
        if case let .hostPort(host, _) = c.endpoint {
            let loop: Bool
            switch host {
            case .ipv4(let a): loop = a.isLoopback
            case .ipv6(let a): loop = a.isLoopback
            default: loop = false
            }
            guard loop else { c.cancel(); return }
        }
        c.start(queue: queue)
        readHead(c, Data())
    }

    private func readHead(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, complete, err in
            guard let self else { return }
            var b = buf; if let data { b.append(data) }
            if let r = b.range(of: Data("\r\n\r\n".utf8)) { self.handle(c, String(decoding: b[..<r.lowerBound], as: UTF8.self)) }
            else if err != nil || complete || b.count > 32_768 { c.cancel() }
            else { self.readHead(c, b) }
        }
    }

    private func handle(_ c: NWConnection, _ head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { return reply(c, "400 Bad Request") }
        let method = parts[0].uppercased()
        let target = String(parts[1])
        let path = String(target.split(separator: "?", maxSplits: 1).first ?? "")
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            if let i = l.firstIndex(of: ":") { headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces) }
        }
        guard method == "GET" || method == "HEAD" else { return reply(c, "405 Method Not Allowed", extra: ["Allow": "GET, HEAD"]) }

        if path == "/install" {
            let q = URLComponents(string: target)?.queryItems?.first { $0.name == "session" }?.value
            let id = q.flatMap(UUID.init(uuidString:)) ?? latest
            guard let id, let s = sessions[id], !s.page.isEmpty else { return reply(c, "404 Not Found", body: "Not Found") }
            return reply(c, "200 OK", body: method == "HEAD" ? "" : s.page,
                         extra: ["Content-Type": "text/html; charset=utf-8", "Content-Length": "\(Data(s.page.utf8).count)", "Cache-Control": "no-store"])
        }

        guard path.hasPrefix("/"), path.hasSuffix(".ipa"),
              let id = UUID(uuidString: String(path.dropFirst().dropLast(4))),
              let s = sessions[id] else { return reply(c, "404 Not Found", body: "Not Found") }
        guard FileManager.default.fileExists(atPath: s.file.path) else { return reply(c, "404 Not Found", body: "Not Found") }

        var start: Int64 = 0, end = s.size - 1, status = "200 OK"
        if let r = headers["range"] {
            guard let rr = Self.range(r, size: s.size) else {
                return reply(c, "416 Range Not Satisfiable", extra: ["Content-Range": "bytes */\(s.size)"])
            }
            (start, end, status) = (rr.0, rr.1, "206 Partial Content")
        }
        let length = s.size == 0 ? 0 : end - start + 1
        var h = ["Content-Type": "application/octet-stream", "Content-Length": "\(length)", "Accept-Ranges": "bytes", "Cache-Control": "no-store"]
        if status.hasPrefix("206") { h["Content-Range"] = "bytes \(start)-\(end)/\(s.size)" }
        let header = Self.head(status, h)
        if method == "HEAD" { c.send(content: header, completion: .contentProcessed { _ in c.cancel() }); return }

        let cb = s.onRequest; DispatchQueue.main.async { cb() }
        c.send(content: header, completion: .contentProcessed { [weak self] e in
            guard let self, e == nil, let fh = try? FileHandle(forReadingFrom: s.file) else { c.cancel(); return }
            do { try fh.seek(toOffset: UInt64(start)) } catch { try? fh.close(); c.cancel(); return }
            self.stream(c, fh, id, remaining: length)
        })
    }

    /// يرسل الملف قطع 256KB — ما يحمّل IPA كامل بالذاكرة
    private func stream(_ c: NWConnection, _ fh: FileHandle, _ id: UUID, remaining: Int64) {
        guard remaining > 0 else {
            try? fh.close()
            c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
            if let cb = sessions[id]?.onFinished { DispatchQueue.main.async { cb() } }
            return
        }
        let data: Data
        do { data = try fh.read(upToCount: Int(min(remaining, 262_144))) ?? Data() } catch { try? fh.close(); c.cancel(); return }
        guard !data.isEmpty else { try? fh.close(); c.cancel(); return }
        c.send(content: data, completion: .contentProcessed { [weak self] e in
            guard let self, e == nil else { try? fh.close(); c.cancel(); return }
            if var s = self.sessions[id] {
                s.sent = min(s.size, s.sent + Int64(data.count)); self.sessions[id] = s
                let p = s.size > 0 ? Double(s.sent) / Double(s.size) : 1, cb = s.onProgress
                DispatchQueue.main.async { cb(p) }
            }
            self.stream(c, fh, id, remaining: remaining - Int64(data.count))
        })
    }

    private func reply(_ c: NWConnection, _ status: String, body: String = "", extra: [String: String] = [:]) {
        var h = extra
        if h["Content-Length"] == nil { h["Content-Length"] = "\(Data(body.utf8).count)" }
        if h["Content-Type"] == nil { h["Content-Type"] = "text/plain; charset=utf-8" }
        var out = Self.head(status, h); out.append(Data(body.utf8))
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }

    private static func head(_ status: String, _ h: [String: String]) -> Data {
        var s = "HTTP/1.1 \(status)\r\nConnection: close\r\n"
        for (k, v) in h { s += "\(k): \(v)\r\n" }
        return Data((s + "\r\n").utf8)
    }

    /// Range واحد: bytes=a-b أو bytes=a- أو bytes=-n
    static func range(_ v: String, size: Int64) -> (Int64, Int64)? {
        guard size > 0, v.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = v.dropFirst(6).split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let b = spec.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard b.count == 2 else { return nil }
        if b[0].isEmpty { guard let n = Int64(b[1]), n > 0 else { return nil }; return (max(0, size - n), size - 1) }
        guard let a = Int64(b[0]), a < size else { return nil }
        let e = b[1].isEmpty ? size - 1 : min(Int64(b[1]) ?? -1, size - 1)
        return e >= a ? (a, e) : nil
    }
}

// MARK: - منسّق التثبيت

/// يملك جلسات التثبيت طول مدتها ويحدّث حالة المهمة بالواجهة.
@MainActor
final class InstallCenter: ObservableObject {
    static let shared = InstallCenter()

    /// صفحة التثبيت الاحتياطية (لما النظام يرفض فتح الرابط مباشرة)
    @Published var fallbackPage: URL?

    private var sessions: [String: UUID] = [:]           // مفتاح المهمة → جلسة

    /// معلومات إعادة التوقيع لما التثبيت يفشل بسبب تعارض (نفس المعرّف مثبت من شهادة ثانية)
    struct RetryContext {
        let p12: URL, profile: URL, password: String
        let team: String
        let rmProvision: Bool, adhoc: Bool
        var attempts = 0
    }
    static let maxRetries = 3
    private var retry: [String: RetryContext] = [:]
    private var watchers: [String: Task<Void, Never>] = [:]

    func setRetry(_ key: String, _ c: RetryContext) { retry[key] = c }
    private var timers: [UUID: Task<Void, Never>] = [:]
    private var background: [UUID: UIBackgroundTaskIdentifier] = [:]
    private let transfers = TransferCenter.shared

    /// مهلة انتظار طلب iOS بعد فتح نافذة التثبيت
    let requestTimeout: TimeInterval = 180
    /// عمر الجلسة الأقصى
    let lifetime: TimeInterval = 15 * 60

    /// يثبّت ملف IPA موقّع. التكرار على نفس المهمة يلغي الجلسة القديمة أولاً.
    func install(key: String, signedIPA file: URL) async {
        end(key)
        setStage(key, "تجهيز الخادم المحلي…", progress: 0)
        let id = UUID()
        sessions[key] = id
        do {
            guard FileManager.default.fileExists(atPath: file.path) else { throw InstallError.missingFile }
            let info = try await Task.detached(priority: .userInitiated) { try SignedIPAReader.read(file) }.value
            let size = ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? NSNumber)?.int64Value ?? 0
            // حالة التطبيق على الجهاز قبل التثبيت (حتى نعرف بعدين إذا تغيّرت)
            let before = await Task.detached(priority: .utility) { DeviceApps.state(of: info.bundleID) }.value

            let session = LoopbackServer.Session(
                file: file, size: size, page: "",
                onRequest: { [weak self] in
                    guard let self, self.sessions[key] == id else { return }
                    // iOS بدأ يسحب الملف: نلغي مهلة الانتظار ونخلي حد أقصى لعمر الجلسة
                    self.schedule(id, key: key, after: self.lifetime, failMessage: InstallError.timedOut.errorDescription)
                    self.setStage(key, "جارٍ إرسال التطبيق… 0٪")
                    self.fallbackPage = nil
                },
                onProgress: { [weak self] p in
                    guard let self, self.sessions[key] == id else { return }
                    self.setStage(key, "جارٍ إرسال التطبيق… \(Int(p * 100))٪", progress: p)
                },
                onFinished: { [weak self] in
                    guard let self, self.sessions[key] == id else { return }
                    // "تم التثبيت" بس إذا الجهاز نفسه أكّد (watchInstall)
                    self.setStage(key, "تم التسليم لـ iOS — جارٍ التثبيت…", progress: 1)
                    self.schedule(id, key: key, after: 200, failMessage: nil)
                    self.watchInstall(key: key, file: file, info: info, before: before)
                }
            )
            beginBackground(id)
            let port = try await LoopbackServer.shared.register(id, session: session)
            let candidates = try SemiLocalInstallLinks.manifestHosts.map {
                try SemiLocalInstallLinks(sessionID: id, port: port, bundleID: info.bundleID, appName: info.name, bundleVersion: info.version, manifestHost: $0)
            }
            let links = try await verify(candidates)
            LoopbackServer.shared.setPage(Self.page(links.installURL, name: info.name), for: id)

            setStage(key, "جاهز للتثبيت")
            let opened = await UIApplication.shared.open(links.installURL)
            if opened {
                setStage(key, "بانتظار iOS… وافق على نافذة التثبيت")
                schedule(id, key: key, after: requestTimeout, failMessage: InstallError.timedOut.errorDescription)
            } else {
                fallbackPage = links.pageURL
                setStage(key, "اضغط Install بالصفحة")
                schedule(id, key: key, after: lifetime, failMessage: InstallError.timedOut.errorDescription)
            }
        } catch {
            fail(key, id, error.localizedDescription)
        }
    }

    /// لما التطبيق بالخلفية: يرسل إشعار، وضغطه يكمل التثبيت.
    func installOrNotify(key: String, title: String, signedIPA file: URL) {
        if UIApplication.shared.applicationState == .active { Task { await install(key: key, signedIPA: file) } }
        else { Notifier.post(title: title, body: "تم التوقيع. اضغط هنا للتثبيت.", installKey: key, file: file) }
    }

    func cancel(_ key: String) {
        end(key); fallbackPage = nil
        watchers.removeValue(forKey: key)?.cancel()
        retry[key] = nil
    }

    // MARK: التأكد من التثبيت، وإعادة المحاولة كنسخة منفصلة

    private enum Outcome { case installed, failed, unknown }

    /// بعد ما iOS سحب الملف: نراقب سجل التطبيقات لحد ~150 ثانية
    private func watchInstall(key: String, file: URL, info: SignedAppInfo, before: DeviceApps.State) {
        watchers[key]?.cancel()
        let team = retry[key]?.team ?? ""
        watchers[key] = Task { [weak self] in
            var outcome = Outcome.unknown
            for _ in 0..<50 {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
                let now = await Task.detached(priority: .utility) { DeviceApps.state(of: info.bundleID) }.value
                if Self.landed(now, before: before, team: team, ourVersion: info.version) { outcome = .installed; break }
            }
            if outcome != .installed {
                let now = await Task.detached(priority: .utility) { DeviceApps.state(of: info.bundleID) }.value
                outcome = Self.failed(now, before: before, team: team, ourVersion: info.version) ? .failed : .unknown
            }
            guard let self, !Task.isCancelled else { return }
            self.watchers[key] = nil
            switch outcome {
            case .installed:
                self.retry[key] = nil
                self.transfers.update(key) { $0.stage = .installing("تم التثبيت ✓"); $0.progress = 1 }
            case .failed:
                await self.retryAsDuplicate(key: key, file: file, info: info)
            case .unknown:
                self.transfers.update(key) { $0.stage = .installing("تم التسليم لـ iOS — تحقق من الشاشة الرئيسية") }
            }
        }
    }

    nonisolated private static func landed(_ s: DeviceApps.State, before: DeviceApps.State, team: String, ourVersion: String) -> Bool {
        guard case .installed(let i) = s else { return false }
        if let t = i.team, !team.isEmpty { return t == team }
        // الفريق غير معروف: نعتبره تثبّت إذا ما جان موجود، أو تغيّر إصداره
        switch before {
        case .absent: return true
        case .installed(let b): return b.version != i.version || b.shortVersion != i.shortVersion
        case .unknown: return i.version == ourVersion
        }
    }

    nonisolated private static func failed(_ s: DeviceApps.State, before: DeviceApps.State, team: String, ourVersion: String) -> Bool {
        switch s {
        case .unknown: return false
        case .absent: return before != .unknown
        case .installed(let i):
            if let t = i.team, !team.isEmpty { return t != team }
            if case .installed(let b) = before { return b == i && b.version != ourVersion }
            return false
        }
    }

    /// iOS رفض التثبيت (نفس التطبيق مثبت من شهادة ثانية): نوقّع نسخة بمعرّف ثاني ونعيد — لحد 3 مرات
    private func retryAsDuplicate(key: String, file: URL, info: SignedAppInfo) async {
        guard var ctx = retry[key], ctx.attempts < Self.maxRetries else {
            retry[key] = nil
            transfers.update(key) { $0.stage = .installFailed("فشل التثبيت. احذف النسخة القديمة من التطبيق وحاول مرة ثانية.") }
            return
        }
        ctx.attempts += 1
        retry[key] = ctx
        transfers.update(key) { $0.stage = .installing("التطبيق مثبت من مصدر ثاني — نثبّته كنسخة منفصلة (\(ctx.attempts)/\(Self.maxRetries))…"); $0.progress = 0 }

        // أول محاولة: معرّف بديل ثابت (حتى التحديثات تستبدل نفس النسخة). بعدها: معرّف جديد كل مرة
        let newID = ctx.attempts == 1 ? DeviceApps.duplicateID(for: info.bundleID) : AppModel.duplicateID(info.bundleID)
        var o = SignOptions()
        o.bundleID = newID; o.rmProvision = ctx.rmProvision; o.adhoc = ctx.adhoc
        do {
            let signed = try await OnDeviceSigner.sign(ipa: file, p12: ctx.p12, profile: ctx.profile, password: ctx.password,
                                                       options: o, originalBundle: info.bundleID) { _ in }
            transfers.update(key) { $0.signedFile = signed }
            await install(key: key, signedIPA: signed)
        } catch {
            retry[key] = nil
            transfers.update(key) { $0.stage = .installFailed(error.localizedDescription) }
        }
    }

    // MARK: داخلي

    private func end(_ key: String) {
        guard let id = sessions.removeValue(forKey: key) else { return }
        timers.removeValue(forKey: id)?.cancel()
        LoopbackServer.shared.unregister(id)
        if let t = background.removeValue(forKey: id) { UIApplication.shared.endBackgroundTask(t) }
    }

    private func fail(_ key: String, _ id: UUID, _ message: String) {
        guard sessions[key] == id else { return }
        end(key)
        transfers.update(key) { $0.stage = .installFailed(message) }
    }

    private func schedule(_ id: UUID, key: String, after: TimeInterval, failMessage: String?) {
        timers[id]?.cancel()
        timers[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(after * 1_000_000_000))
            guard !Task.isCancelled, let self, self.sessions[key] == id else { return }
            if let failMessage { self.fail(key, id, failMessage) } else { self.end(key) }
        }
    }

    private func setStage(_ key: String, _ text: String, progress: Double? = nil) {
        transfers.update(key) { j in
            j.stage = .installing(text)
            if let progress { j.progress = progress }
        }
    }

    private func beginBackground(_ id: UUID) {
        background[id] = UIApplication.shared.beginBackgroundTask(withName: "install-\(id.uuidString)") { [weak self] in
            Task { @MainActor in
                if let t = self?.background.removeValue(forKey: id) { UIApplication.shared.endBackgroundTask(t) }
            }
        }
    }

    /// قبل فتح التثبيت: المسار المحلي يرد، وأول مولّد manifest يرجّع plist يشير لنفس الرابط بالضبط
    private func verify(_ candidates: [SemiLocalInstallLinks]) async throws -> SemiLocalInstallLinks {
        guard let first = candidates.first else { throw InstallError.invalidURL }
        var head = URLRequest(url: first.packageURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        head.httpMethod = "HEAD"
        guard let (_, r) = try? await URLSession.shared.data(for: head), (r as? HTTPURLResponse)?.statusCode == 200 else {
            throw InstallError.serverUnreachable
        }
        var lastError: Error = InstallError.invalidURL
        for links in candidates {
            do { try await verifyManifest(links); return links }
            catch { lastError = error }
        }
        throw lastError
    }

    private func verifyManifest(_ links: SemiLocalInstallLinks) async throws {
        let req = URLRequest(url: links.manifestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) }
        catch { throw InstallError.manifestUnavailable(error.localizedDescription) }
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw InstallError.manifestUnavailable("HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let items = plist["items"] as? [[String: Any]],
              let assets = items.first?["assets"] as? [[String: Any]],
              assets.contains(where: { ($0["url"] as? String) == links.packageURL.absoluteString })
        else { throw InstallError.manifestUnavailable("الرد ما يشير للملف الصحيح") }
    }

    static func page(_ itms: URL, name: String) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
             .replacingOccurrences(of: "'", with: "&#39;").replacingOccurrences(of: "<", with: "&lt;")
             .replacingOccurrences(of: ">", with: "&gt;")
        }
        return """
        <!DOCTYPE html>
        <html lang="ar" dir="rtl">
        <head>
          <meta charset="UTF-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>Install App</title>
          <style>body{font-family:-apple-system,sans-serif;background:#000;color:#fff;text-align:center;padding:64px 16px}
          a{display:inline-block;margin-top:24px;padding:14px 32px;border-radius:14px;background:#0a84ff;color:#fff;text-decoration:none;font-weight:600}</style>
        </head>
        <body>
          <h1>جاهز للتثبيت</h1>
          <p>\(esc(name))</p>
          <a href="\(esc(itms.absoluteString))">Install App</a>
        </body>
        </html>
        """
    }
}
