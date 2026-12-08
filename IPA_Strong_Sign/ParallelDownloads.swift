import Foundation
import UIKit

/// تنزيل سريع: الملف ينقسم لقطع وتنزل بنفس الوقت (لحد 8 اتصالات)، مثل برامج التنزيل.
/// الاتصال اللي يخلص قطعته يساعد بأكبر قطعة باقية، بس إذا باقيها كبير (كل قسمة تكلّف اتصال جديد يبدي من الصفر).
/// إذا السيرفر رفض بعض الاتصالات (حد للاتصالات)، التنزيل يكمل بعدد الاتصالات اللي قبلها بدل ما يعيد ويتأخر.
/// السيرفرات مثل GitHub تحدّد سرعة كل اتصال، فعدة اتصالات = سرعة أعلى بكثير.
/// - والتطبيق مفتوح: القطع تنزل بجلسة عادية وتنكتب مباشرة بمكانها بالملف.
/// - من تطلع من التطبيق: الأجزاء الباقية تنتقل لجلسة الخلفية (كل جزء طلب Range) وتكمل.
/// - الحالة تنحفظ، فإذا التطبيق انسد يكمل من نفس النقطة.
/// - إذا السيرفر ما يدعم Range أو الملف صغير: تنزيل عادي باتصال واحد.
/// سيرفرات محدودة (iKiraPlus): اتصالات أقل، محاولات محدودة بانتظار متزايد، وتوقف فوري إذا رفض السيرفر.
/// باقي المصادر تبقى على السلوك العادي.
enum DownloadPolicy {
    static let gentleHosts: Set<String> = ["dl.ikiraplus.workers.dev"]
    static func isGentle(_ url: URL) -> Bool { gentleHosts.contains(url.host?.lowercased() ?? "") }
    static let gentleConnections = 4
    static let gentleRetries = 3
    /// أطول انتظار نقبله من Retry-After قبل ما نوقف التنزيل
    static let maxRetryAfter: Double = 300

    /// انتظار متزايد مع عشوائية: 1-2 ث، 2-4 ث، 4-8 ث...
    static func backoff(_ attempt: Int) -> Double {
        let base = min(30, pow(2, Double(max(0, attempt - 1))))
        return base + Double.random(in: 0...base)
    }

    /// Retry-After: ثواني أو تاريخ HTTP
    static func retryAfter(_ http: HTTPURLResponse?) -> Double? {
        guard let v = http?.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
        if let n = Double(v) { return max(0, n) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f.date(from: v).map { max(0, $0.timeIntervalSinceNow) }
    }
}

final class ParallelDownloads: NSObject, URLSessionDataDelegate {
    static let shared = ParallelDownloads()

    static let maxConnections: Int = {
        #if DEBUG
        let v = UserDefaults.standard.integer(forKey: "dlConnections"); if v > 0 { return v }   // مقارنة بالمحاكي
        #endif
        return 8
    }()
    static let minPartSize: Int64 = 4 << 20       // 4 م.ب لكل قطعة على الأقل
    /// نقسم قطعة شغالة بس إذا كل نص يبقى 8 م.ب أو أكثر (0 = بدون تقسيم)
    static let minStealSize: Int64 = {
        #if DEBUG
        if UserDefaults.standard.object(forKey: "dlStealMB") != nil { return Int64(UserDefaults.standard.integer(forKey: "dlStealMB")) << 20 }
        #endif
        return 8 << 20
    }()
    static let minParallelSize: Int64 = 8 << 20   // أصغر من 8 م.ب: اتصال واحد يكفي

    struct Part: Codable { var start: Int64; var end: Int64; var pos: Int64; var isDone: Bool { pos > end } }
    struct State: Codable {
        var key: String; var title: String; var icon: String?
        var url: URL; var total: Int64; var target: String
        var parts: [Part]
        var inBackground = false
        var started: Date?
        /// أكثر عدد اتصالات يقبله السيرفر لهذا التنزيل (ينعرف لما يرفض اتصال)
        var cap: Int?
        /// الرابط الأصلي إذا السيرفر حوّلنا لرابط تخزين مباشر (نرجعله بس إذا الرابط المباشر انتهى)
        var origin: URL?
        /// التنزيل وقف (انقطع/انتهى الرابط): الملف والتقدّم محفوظين، ويكمل من نفس النقطة.
        /// اختياري حتى الحالات المحفوظة من نسخة أقدم تنقرى عادي.
        var paused: Bool?
        var downloaded: Int64 { parts.reduce(0) { $0 + ($1.pos - $1.start) } }
        var gentle: Bool { DownloadPolicy.isGentle(url) }
        var limit: Int { min(cap ?? Int.max, gentle ? DownloadPolicy.gentleConnections : ParallelDownloads.maxConnections) }
        var maxRetries: Int { gentle ? DownloadPolicy.gentleRetries : ParallelDownloads.maxStalledRetries }
    }

    private let q = DispatchQueue(label: "com.ipastrong.sign.parallel")
    private var states: [String: State] = [:]
    private struct Running { let key: String; let part: Int; let session: Int; let fh: FileHandle; var ok = false; var status = 0; var retryAfter: Double? }
    private var running: [ObjectIdentifier: Running] = [:]   // الطلب → جزء (taskIdentifier يتكرر بين الجلسات)
    private var retries: [String: Int] = [:]           // "key#part" → محاولات متتالية بدون تقدّم
    private var attemptStart: [String: Int64] = [:]    // "key#part" → النقطة اللي بدت منها آخر محاولة
    private var shown: [String: Double] = [:]          // آخر نسبة انعرضت (ما ترجع لورا)
    private var notBefore: [String: Date] = [:]        // "key#part" → ما ينطلب قبل هذا الوقت (انتظار بين المحاولات)
    static let maxStalledRetries = 12

    /// يحسب محاولة فاشلة: إذا الجزء تقدّم من آخر محاولة، العدّاد يرجع صفر (الشبكة بطيئة مو مقطوعة)
    /// بالسيرفرات المحدودة العدّاد ما يرجع صفر أبداً (حد ثابت للمحاولات)
    private func countFailure(_ key: String, _ i: Int, pos: Int64, gentle: Bool = false) -> Int {
        let rk = "\(key)#\(i)"
        if !gentle, let s = attemptStart[rk], pos > s { retries[rk] = 0 }
        attemptStart[rk] = pos
        let n = (retries[rk] ?? 0) + 1
        retries[rk] = n
        return n
    }
    private var lastReport: [String: TimeInterval] = [:]
    private var lastPersist: TimeInterval = 0
    /// تقدّم الأجزاء اللي تنزل بجلسة الخلفية (مفتاح → جزء → بايتات)
    private var bgWritten: [String: [Int: Int64]] = [:]
    private static let defaultsKey = "parallelDownloads"

    /// كل جزء بجلسة مستقلة = اتصال TCP مستقل. بجلسة وحدة iOS يجمع كل الأجزاء على اتصال HTTP/2 واحد
    /// (سيرفرات GitHub تدعم HTTP/2)، فالـ 8 أجزاء تتقاسم نفس سرعة الاتصال الواحد وأي ضياع بالشبكة يوقفها كلها.
    private lazy var sessions: [URLSession] = (0..<Self.maxConnections).map { _ in makeSession() }

    private func makeSession() -> URLSession {
        let c = URLSessionConfiguration.default
        c.httpMaximumConnectionsPerHost = Self.maxConnections
        c.timeoutIntervalForRequest = 120
        c.timeoutIntervalForResource = 60 * 60 * 6
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        let oq = OperationQueue(); oq.maxConcurrentOperationCount = 1; oq.underlyingQueue = q
        return URLSession(configuration: c, delegate: self, delegateQueue: oq)
    }

    private func allTasks(_ body: @escaping ([URLSessionTask]) -> Void) {
        let g = DispatchGroup(); var all: [URLSessionTask] = []; let lock = NSLock()
        for s in sessions { g.enter(); s.getAllTasks { t in lock.lock(); all += t; lock.unlock(); g.leave() } }
        g.notify(queue: q) { body(all) }
    }

    private var transfers: TransferCenter { .shared }

    override init() {
        super.init()
        if let d = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let s = try? JSONDecoder().decode([String: State].self, from: d) { states = s }
        // ننقل للخلفية لحظة ما يبدأ التطبيق يطلع (willResignActive)، مو بعد ما يصير بالخلفية:
        // iOS يأجّل أي تنزيل ينطلب والتطبيق بالخلفية (يعتبره "غير مستعجل") — وهذا اللي جان يوقّف التنزيل
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.moveToBackground()
        }
        // تنزيل بدأ والتطبيق أصلاً غير نشط (فوقه تنبيه): willResignActive ما يتكرر، فننقله هنا
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.moveToBackground()
        }
        // رجعت للتطبيق: التنزيلات اللي وقفت تكمل وحدها من نفس النقطة
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.resumePausedDownloads()
        }
        // تنزيل واقف أكثر من 7 أيام: نحذفه حتى ما ياخذ مساحة
        let old = Date().addingTimeInterval(-7 * 24 * 3600)
        for (key, st) in states where st.paused == true && (st.started ?? .distantPast) < old {
            try? FileManager.default.removeItem(atPath: st.target)
            states[key] = nil
        }
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(states), forKey: Self.defaultsKey)
    }

    // MARK: البدء

    /// يفحص السيرفر: إذا يدعم Range والملف كبير → تنزيل متوازي، وإلا fallback (اتصال واحد)
    func start(_ url: URL, key: String, title: String, icon: URL?, fallback: @escaping () -> Void) {
        // نفس التطبيق نزل منه جزء قبل: نكمل من نفس النقطة بدل ما نبدي من الصفر
        let saved: State? = q.sync {
            guard let st = states[key], FileManager.default.fileExists(atPath: st.target) else { return nil }
            return st
        }
        if let saved {
            let probeURL = saved.origin ?? url
            // شغال أصلاً: نرجّع الشريط لحالة التنزيل بدل ما يبقى "بالانتظار"
            let showRunning = {
                DispatchQueue.main.async {
                    self.transfers.update(key) { $0.stage = .downloading; $0.progress = Double(saved.downloaded) / Double(max(1, saved.total)) }
                }
            }
            if saved.paused != true {
                if q.sync(execute: { running.values.contains { $0.key == key } }) { showRunning(); return }
                if saved.inBackground {
                    // أجزاء الخلفية ممكن ماتت (التطبيق انحدّث أو انسد): إذا ماكو وحدة شغالة نكمل إحنا
                    transfers.hasBackgroundParts(key) { [weak self] has in
                        guard let self else { return }
                        if has { showRunning(); return }
                        self.q.async {
                            self.states[key]?.inBackground = false
                            self.states[key]?.paused = true
                            self.persist()
                            DispatchQueue.main.async { self.resume(key, probeURL: probeURL, fallback: fallback) }
                        }
                    }
                    return
                }
            }
            resume(key, probeURL: probeURL, fallback: fallback)
            return
        }
        var probe = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        probe.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let t = URLSession.shared.dataTask(with: probe) { [weak self] _, resp, err in
            #if DEBUG
            SelfTest.log("probe status=\((resp as? HTTPURLResponse)?.statusCode ?? -1) range=\((resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range") ?? "-") err=\(err.map { "\($0)" } ?? "-")")
            #endif
            if DownloadPolicy.isGentle(url), (resp as? HTTPURLResponse)?.statusCode == 403 {
                DispatchQueue.main.async { TransferCenter.shared.update(key) { $0.stage = .failed("فشل التنزيل: السيرفر رفض الطلب (403)") } }
                return
            }
            guard let self, err == nil, let http = resp as? HTTPURLResponse, http.statusCode == 206,
                  let total = Self.totalSize(http), total >= Self.minParallelSize
            else { DispatchQueue.main.async { fallback() }; return }
            // iKiraPlus: إذا السيرفر يحوّل لرابط تخزين مباشر، الأجزاء تنزل من الرابط المباشر (سرعة كاملة)
            // وسيرفرهم ما ينطلب منه غير هالطلب الواحد. إذا الرابط المباشر انتهى نرجعله مرة وحدة.
            if DownloadPolicy.isGentle(url), let final = http.url, final.host != url.host, !DownloadPolicy.isGentle(final) {
                self.q.async { self.begin(final, key: key, title: title, icon: icon, total: total, origin: url) }
                return
            }
            // نحفظ الرابط الأصلي مو النهائي: روابط GitHub النهائية (objects.githubusercontent) تنتهي بعد دقائق،
            // فكل اتصال يتبع التحويل بنفسه وما يتأثر إذا التنزيل طوّل أو كمل بعدين
            self.q.async { self.begin(url, key: key, title: title, icon: icon, total: total) }
        }
        t.resume()
    }

    /// بداية القطعة من Content-Range: "bytes a-b/total" → a
    static func rangeStart(_ http: HTTPURLResponse) -> Int64? {
        guard let cr = http.value(forHTTPHeaderField: "Content-Range"),
              let sp = cr.firstIndex(of: " "), let dash = cr.firstIndex(of: "-") else { return nil }
        return Int64(cr[cr.index(after: sp)..<dash].trimmingCharacters(in: .whitespaces))
    }

    private static func totalSize(_ http: HTTPURLResponse) -> Int64? {
        guard let cr = http.value(forHTTPHeaderField: "Content-Range"), let slash = cr.lastIndex(of: "/") else { return nil }
        return Int64(cr[cr.index(after: slash)...].trimmingCharacters(in: .whitespaces))
    }

    private func begin(_ url: URL, key: String, title: String, icon: URL?, total: Int64, origin: URL? = nil) {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Incoming", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent(UUID().uuidString + ".part")
        FileManager.default.createFile(atPath: target.path, contents: nil)

        let limit = DownloadPolicy.isGentle(url) ? DownloadPolicy.gentleConnections : Self.maxConnections
        let n = Int(max(2, min(Int64(limit), total / Self.minPartSize)))
        let size = (total + Int64(n) - 1) / Int64(n)
        var parts: [Part] = []
        var s: Int64 = 0
        while s < total { let e = min(total - 1, s + size - 1); parts.append(Part(start: s, end: e, pos: s)); s = e + 1 }

        states[key] = State(key: key, title: title, icon: icon?.absoluteString, url: url, total: total, target: target.path, parts: parts, started: Date())
        states[key]?.origin = origin
        persist()
        for i in parts.indices { launch(key, part: i) }
    }

    /// الجلسة الأقل استخداماً: كل قطعة على اتصال مستقل قدر الإمكان
    private func freeSession() -> Int {
        var use = [Int](repeating: 0, count: sessions.count)
        for r in running.values { use[r.session] += 1 }
        return use.indices.min { use[$0] < use[$1] } ?? 0
    }

    private func launch(_ key: String, part i: Int, session: Int? = nil) {
        guard let st = states[key], !st.inBackground, st.paused != true, i < st.parts.count, !st.parts[i].isDone,
              // نفس القطعة ما تنطلب مرتين بنفس الوقت
              !running.values.contains(where: { $0.key == key && $0.part == i }),
              // ولا أكثر من الاتصالات اللي يقبلها السيرفر: القطعة تنتظر لحد ما يفرغ اتصال
              running.values.filter({ $0.key == key }).count < st.limit,
              // قطعة تنتظر دورها بعد فشل (انتظار متزايد): ما تنطلب قبل وقتها
              (notBefore["\(key)#\(i)"] ?? .distantPast).timeIntervalSinceNow <= 0.05,
              let fh = FileHandle(forWritingAtPath: st.target) else { return }
        let p = st.parts[i]
        var r = URLRequest(url: st.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        r.setValue("bytes=\(p.pos)-\(p.end)", forHTTPHeaderField: "Range")
        let si = session ?? freeSession()
        let t = sessions[si].dataTask(with: r)
        running[ObjectIdentifier(t)] = Running(key: key, part: i, session: si, fh: fh)
        t.priority = URLSessionTask.highPriority
        t.resume()
    }

    // MARK: URLSessionDataDelegate (على q)

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        // لازم 206 ويبدأ بالضبط من النقطة اللي طلبناها — بعض السيرفرات/الكاش ترجّع قطعة ثانية
        let http = response as? HTTPURLResponse
        if var r = running[ObjectIdentifier(dataTask)] {
            r.status = http?.statusCode ?? 0; r.retryAfter = DownloadPolicy.retryAfter(http)
            running[ObjectIdentifier(dataTask)] = r
        }
        guard let http, http.statusCode == 206,
              var r = running[ObjectIdentifier(dataTask)], let st = states[r.key],
              Self.rangeStart(http) == st.parts[r.part].pos else {
            completionHandler(.cancel); return
        }
        r.ok = true; running[ObjectIdentifier(dataTask)] = r
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        // بعد الانتقال للخلفية ما نكتب: جلسة الخلفية تكمل من النقطة اللي انحفظت
        guard let r = running[ObjectIdentifier(dataTask)], var st = states[r.key], !st.inBackground else { return }
        let p = st.parts[r.part]
        let room = p.end - p.pos + 1
        // القطعة خلصت (أو انقسمت ونصها الثاني صار لاتصال ثاني): نوقف الطلب بدل ما ينزل بيانات زايدة
        guard room > 0 else { dataTask.cancel(); return }
        let chunk = Int64(data.count) > room ? data.prefix(Int(room)) : data
        do { try r.fh.seek(toOffset: UInt64(p.pos)); try r.fh.write(contentsOf: chunk) } catch { dataTask.cancel(); return }
        st.parts[r.part].pos += Int64(chunk.count)
        states[r.key] = st
        report(r.key, st)
        if st.parts[r.part].isDone { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let r = running.removeValue(forKey: ObjectIdentifier(task)) else { return }
        try? r.fh.close()
        guard let st = states[r.key] else { return }
        if st.inBackground { persist(); return }                  // انتقل لجلسة الخلفية — مو خطأ
        if st.parts[r.part].isDone {
            persist()
            if st.parts.allSatisfy(\.isDone) { finish(r.key) }
            else if !launchWaiting(r.key, session: r.session) { steal(r.key, session: r.session) }
            return
        }
        // الرابط المباشر انتهى: نجيب رابط جديد من السيرفر الأصلي (طلب واحد) والأجزاء تكمل من مكانها
        if st.origin != nil, [401, 403, 404, 410].contains(r.status) || refreshing.contains(r.key) {
            if refreshing.contains(r.key) || refreshURL(r.key) { return }
        }
        // السيرفر المحدود رفض: نوقف فوراً بدون محاولات
        if st.gentle && r.status == 403 { fail(r.key, "السيرفر رفض الطلب (403)"); return }
        // الجزء ما كمل: نكمل من نفس النقطة (البيانات المنكتبة ما تضيع)
        let n = countFailure(r.key, r.part, pos: st.parts[r.part].pos, gentle: st.gentle)
        #if DEBUG
        SelfTest.log("part \(r.part) retry \(n) ok=\(r.ok) pos=\(st.parts[r.part].pos) end=\(st.parts[r.part].end) err=\(error.map { "\($0)" } ?? "-")")
        #endif
        if !st.gentle && !r.ok && n == 1 && st.downloaded == 0 && running.values.allSatisfy({ $0.key != r.key || !$0.ok }) {
            // السيرفر رفض Range من البداية → نرجع للتنزيل العادي
            fallbackToSingle(r.key); return
        }
        // السيرفر رفض هذا الاتصال وغيره شغال (حد للاتصالات): نكمل بالشغالين، والقطعة تنتظر دورها
        let working = running.values.filter { $0.key == r.key && $0.ok }.count
        if !r.ok && working >= 1 {
            let cap = max(1, min(working, st.cap ?? Self.maxConnections))
            if cap != st.cap { states[r.key]?.cap = cap; persist() }
            #if DEBUG
            SelfTest.log("server limit: continue with \(cap) connections")
            #endif
        }
        if n <= st.maxRetries {
            var delay = st.gentle ? DownloadPolicy.backoff(n) : Double(min(n, 10))
            if st.gentle, r.status == 429 {
                let wait = r.retryAfter ?? delay
                guard wait <= DownloadPolicy.maxRetryAfter else { fail(r.key, "السيرفر مشغول، حاول بعدين (429)"); return }
                delay = max(delay, wait)
            }
            if st.gentle { notBefore["\(r.key)#\(r.part)"] = Date().addingTimeInterval(delay) }
            q.asyncAfter(deadline: .now() + delay) { [weak self] in self?.launch(r.key, part: r.part) }
        } else {
            fail(r.key, (error as NSError?)?.localizedDescription ?? "انقطع التنزيل")
        }
    }

    private var refreshing: Set<String> = []
    private var lastRefresh: [String: Date] = [:]

    /// يطلب رابط مباشر جديد من الرابط الأصلي. يرجّع true إذا بدا الطلب
    private func refreshURL(_ key: String) -> Bool {
        guard let st = states[key], let origin = st.origin, !refreshing.contains(key),
              Date().timeIntervalSince(lastRefresh[key] ?? .distantPast) > 60 else { return false }
        refreshing.insert(key); lastRefresh[key] = Date()
        var probe = URLRequest(url: origin, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        probe.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        URLSession.shared.dataTask(with: probe) { [weak self] _, resp, _ in
            guard let self else { return }
            self.q.async {
                self.refreshing.remove(key)
                guard self.states[key] != nil else { return }
                guard let http = resp as? HTTPURLResponse, http.statusCode == 206, let u = http.url else {
                    self.fail(key, "انتهت صلاحية رابط التنزيل"); return
                }
                self.states[key]?.url = u
                self.persist()
                for i in self.states[key]?.parts.indices ?? 0..<0 { self.launch(key, part: i) }
            }
        }.resume()
        return true
    }

    /// اتصال فرغ: ياخذ قطعة منتظرة (ما بدت أو رفضها السيرفر قبل). يرجّع true إذا لگى وحدة
    private func launchWaiting(_ key: String, session: Int) -> Bool {
        guard let st = states[key], !st.inBackground,
              let i = st.parts.indices.first(where: { i in
                  !st.parts[i].isDone && !running.values.contains(where: { $0.key == key && $0.part == i })
              }) else { return false }
        launch(key, part: i, session: session)
        return true
    }

    /// اتصال فرغ وماكو قطع منتظرة: ياخذ النص الثاني من أكبر قطعة باقية وينزله بنفس الوقت
    private func steal(_ key: String, session: Int) {
        guard Self.minStealSize > 0, var st = states[key], !st.inBackground else { return }
        var best = -1, bestLeft: Int64 = 0
        for (i, p) in st.parts.enumerated() where !p.isDone && p.end - p.pos + 1 > bestLeft {
            best = i; bestLeft = p.end - p.pos + 1
        }
        guard best >= 0, bestLeft >= Self.minStealSize * 2 else { return }
        let old = st.parts[best]
        let mid = old.pos + bestLeft / 2
        st.parts[best].end = mid - 1
        st.parts.append(Part(start: mid, end: old.end, pos: mid))
        states[key] = st
        #if DEBUG
        SelfTest.log("steal part \(best) -> new part \(st.parts.count - 1) [\(mid)-\(old.end)]")
        #endif
        persist()
        launch(key, part: st.parts.count - 1, session: session)
    }

    private func report(_ key: String, _ st: State) {
        let now = Date().timeIntervalSince1970
        guard now - (lastReport[key] ?? 0) >= 0.15 else { return }
        lastReport[key] = now
        // نحفظ التقدّم كل ثانيتين: إذا iOS سكّر التطبيق، يكمل من هنا مو من الصفر
        if now - lastPersist >= 2 { lastPersist = now; persist() }
        let inFlight = bgWritten[key]?.values.reduce(0, +) ?? 0
        let p = max(shown[key] ?? 0, min(1, Double(st.downloaded + inFlight) / Double(max(1, st.total))))
        shown[key] = p
        DispatchQueue.main.async { self.transfers.update(key) { $0.stage = .downloading; $0.progress = p } }
    }

    // MARK: النهاية

    private func finish(_ key: String) {
        bgWritten[key] = nil; shown[key] = nil
        guard let st = states.removeValue(forKey: key) else { return }
        persist()
        retries = retries.filter { !$0.key.hasPrefix(key + "#") }
        notBefore = notBefore.filter { !$0.key.hasPrefix(key + "#") }
        let part = URL(fileURLWithPath: st.target)
        let dest = part.deletingPathExtension().appendingPathExtension("ipa")
        do { try FileManager.default.moveItem(at: part, to: dest) }
        catch { DispatchQueue.main.async { self.transfers.update(key) { $0.stage = .failed("تعذّر حفظ الملف") } }; return }
        #if DEBUG
        SelfTest.parallelFinished(file: dest, state: st)
        #endif
        // نتأكد إن الملف المجمّع IPA سليم قبل ما نسلّمه. إذا لا: نعيد التنزيل باتصال واحد تلقائياً
        DispatchQueue.global(qos: .userInitiated).async {
            if (try? IPAReader.read(dest)) != nil {
                DispatchQueue.main.async { self.transfers.deliverDownload(key: key, title: st.title, file: dest) }
            } else {
                try? FileManager.default.removeItem(at: dest)
                DispatchQueue.main.async {
                    self.transfers.update(key) { $0.stage = .downloading; $0.progress = 0 }
                    self.transfers.singleDownload(st.url, key: key, title: st.title, icon: st.icon.flatMap(URL.init(string:)))
                }
            }
        }
    }

    private func fail(_ key: String, _ message: String) {
        #if DEBUG
        SelfTest.log("fail \(message)")
        #endif
        cancelTasks(key)
        transfers.cancelBackgroundParts(key)
        // ما نحذف اللي نزل: التنزيل يوقف مؤقتاً ويكمل من نفس النقطة (لما ترجع للتطبيق أو تضغط احصل)
        if let st = states[key], st.downloaded > 0, FileManager.default.fileExists(atPath: st.target) {
            states[key]?.paused = true
            states[key]?.inBackground = false
            clearRetries(key)
            persist()
            let p = Double(st.downloaded) / Double(max(1, st.total))
            DispatchQueue.main.async {
                self.transfers.update(key) { $0.stage = .failed("وقف التنزيل عند \(Int(p * 100))٪ — يكمل من نفس المكان لما ترجع للتطبيق أو تضغط احصل") }
                Notifier.post(title: st.title, body: "وقف التنزيل عند \(Int(p * 100))٪. افتح StrongStore حتى يكمل من نفس المكان.")
            }
            return
        }
        if let st = states.removeValue(forKey: key) { try? FileManager.default.removeItem(atPath: st.target) }
        persist()
        DispatchQueue.main.async {
            self.transfers.update(key) { $0.stage = .failed("فشل التنزيل: \(message)") }
            Notifier.post(title: "التنزيل", body: message)
        }
    }

    private func clearRetries(_ key: String) {
        retries = retries.filter { !$0.key.hasPrefix(key + "#") }
        attemptStart = attemptStart.filter { !$0.key.hasPrefix(key + "#") }
        notBefore = notBefore.filter { !$0.key.hasPrefix(key + "#") }
    }

    /// رجعت للتطبيق: كل تنزيل واقف يكمل من نفس النقطة
    private func resumePausedDownloads() {
        let keys: [(String, URL)] = q.sync { states.values.filter { $0.paused == true }.map { ($0.key, $0.origin ?? $0.url) } }
        for (key, url) in keys {
            resume(key, probeURL: url) { [weak self] in
                // الملف تغيّر بالسيرفر: لازم ينزل من جديد، بس بس إذا المستخدم ضغط احصل
                self?.transfers.update(key) { $0.stage = .failed("الملف تغيّر بالسيرفر — اضغط احصل حتى ينزل من جديد") }
            }
        }
    }

    /// يكمل تنزيل محفوظ: يجيب رابط جديد (الروابط المباشرة تنتهي) ويطلب الأجزاء الباقية بس
    private func resume(_ key: String, probeURL: URL, fallback: @escaping () -> Void) {
        let claimed: State? = q.sync {
            guard let st = states[key], st.paused == true || !running.values.contains(where: { $0.key == key }) else { return nil }
            states[key]?.paused = nil
            return st
        }
        guard let st = claimed else { return }
        DispatchQueue.main.async {
            self.transfers.upsert(Job(id: key, kind: .download, title: st.title, iconURL: st.icon.flatMap(URL.init(string:)),
                                      stage: .downloading, progress: Double(st.downloaded) / Double(max(1, st.total))))
        }
        var probe = URLRequest(url: probeURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        probe.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        URLSession.shared.dataTask(with: probe) { [weak self] _, resp, err in
            guard let self else { return }
            self.q.async {
                guard let st = self.states[key] else { return }
                guard err == nil, let http = resp as? HTTPURLResponse, http.statusCode == 206,
                      Self.totalSize(http) == st.total else {
                    // الملف تغيّر بالسيرفر أو ما يدعم الاستكمال
                    if let http = resp as? HTTPURLResponse, http.statusCode == 206 || http.statusCode == 200 {
                        try? FileManager.default.removeItem(atPath: st.target)
                        self.states[key] = nil; self.persist()
                        DispatchQueue.main.async { fallback() }
                    } else {
                        self.states[key]?.paused = true; self.persist()
                        DispatchQueue.main.async {
                            self.transfers.update(key) { $0.stage = .failed("ما گدرنا نوصل للسيرفر — يكمل من نفس المكان لما ترجع أو تضغط احصل") }
                        }
                    }
                    return
                }
                // رابط التخزين المباشر الجديد (iKiraPlus) أو نفس الرابط
                if st.origin != nil, let final = http.url { self.states[key]?.url = final }
                self.states[key]?.inBackground = false
                self.states[key]?.cap = nil
                self.clearRetries(key)
                self.persist()
                #if DEBUG
                SelfTest.log("resume \(key) at \(st.downloaded)/\(st.total)")
                #endif
                if st.parts.allSatisfy(\.isDone) { self.finish(key); return }
                for i in st.parts.indices { self.launch(key, part: i) }
            }
        }.resume()
    }

    private func fallbackToSingle(_ key: String) {
        #if DEBUG
        SelfTest.log("fallback to single connection")
        #endif
        cancelTasks(key)
        guard let st = states.removeValue(forKey: key) else { return }
        try? FileManager.default.removeItem(atPath: st.target)
        persist()
        DispatchQueue.main.async { self.transfers.singleDownload(st.url, key: key, title: st.title, icon: st.icon.flatMap(URL.init(string:))) }
    }

    private func cancelTasks(_ key: String) {
        allTasks { [weak self] tasks in
            guard let self else { return }
            for t in tasks where self.running[ObjectIdentifier(t)]?.key == key { t.cancel() }
        }
    }

    func cancel(_ key: String) {
        q.async { [self] in
            cancelTasks(key)
            if let st = states.removeValue(forKey: key) { try? FileManager.default.removeItem(atPath: st.target) }
            persist()
        }
    }

    // MARK: الخلفية

    /// التطبيق راح للخلفية: الأجزاء الباقية تنتقل لجلسة الخلفية مالت iOS (تكمل حتى لو التطبيق انسد)
    private func moveToBackground() {
        // التطبيق يبقى شغال بالخلفية (KeepAlive): نكمل بالاتصال المباشر — أسرع، وما يضيع شي إذا انقطع اتصال
        if KeepAlive.shared.isActive { return }
        let bg = BackgroundTime.begin("parallel-handoff")
        // متزامن: الطلبات لازم تنعمل قبل ما يصير التطبيق بالخلفية
        q.sync { [self] in
            defer { BackgroundTime.end(bg) }
            for key in states.keys where !(states[key]?.inBackground ?? true) {
                states[key]?.inBackground = true
                guard let st = states[key] else { continue }
                for (i, p) in st.parts.enumerated() where !p.isDone {
                    var r = URLRequest(url: st.url)
                    r.setValue("bytes=\(p.pos)-\(p.end)", forHTTPHeaderField: "Range")
                    transfers.backgroundPart(r, key: key, title: st.title, icon: st.icon, part: i)
                }
            }
            persist()
            allTasks { tasks in tasks.forEach { $0.cancel() } }
        }
    }

    /// جزء خلص بجلسة الخلفية: ننسخ بياناته لمكانه بالملف (لازم قبل ما ترجع الدالة)
    func backgroundPartFinished(key: String, part i: Int, file: URL, response: URLResponse?) {
        q.sync {
            guard var st = states[key], i < st.parts.count else { return }
            // بعد الاستئناف، الرد الأخير يبدأ من نقطة أبعد — المهم الملف فيه الجزء كامل من pos لـ end
            let size = ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? NSNumber)?.int64Value ?? -1
            guard let http = response as? HTTPURLResponse, http.statusCode == 206,
                  let start = Self.rangeStart(http), start >= st.parts[i].pos, start <= st.parts[i].end,
                  size == st.parts[i].end - st.parts[i].pos + 1,
                  let src = try? FileHandle(forReadingFrom: file),
                  let dst = FileHandle(forWritingAtPath: st.target) else {
                backgroundPartFailed(key: key, part: i, response: response as? HTTPURLResponse); return
            }
            defer { try? src.close(); try? dst.close() }
            var pos = st.parts[i].pos
            do {
                try dst.seek(toOffset: UInt64(pos))
                while let chunk = try src.read(upToCount: 1 << 20), !chunk.isEmpty {
                    let room = st.parts[i].end - pos + 1
                    guard room > 0 else { break }
                    let c = Int64(chunk.count) > room ? chunk.prefix(Int(room)) : chunk
                    try dst.write(contentsOf: c)
                    pos += Int64(c.count)
                }
            } catch { return }
            st.parts[i].pos = pos
            states[key] = st
            bgWritten[key]?[i] = nil
            persist()
            if st.parts.allSatisfy(\.isDone) { finish(key) }
        }
    }

    /// تقدّم جزء بجلسة الخلفية — حتى النسبة تبقى تتحرك
    func backgroundProgress(key: String, part i: Int, written: Int64) {
        q.async { [self] in
            guard let st = states[key] else { return }
            bgWritten[key, default: [:]][i] = written
            report(key, st)
        }
    }

    /// جزء فشل بجلسة الخلفية: يكمل من نفس النقطة (resume data) إذا ممكن، وإلا يعيد طلبه
    func backgroundPartFailed(key: String, part i: Int, resumeData: Data? = nil, response: HTTPURLResponse? = nil) {
        q.async { [self] in
            // التنزيل وقف أو رجع للاتصال المباشر: ما نعيد طلب الجزء بجلسة الخلفية
            guard let st = states[key], i < st.parts.count, !st.parts[i].isDone, st.inBackground, st.paused != true else { return }
            if st.gentle && response?.statusCode == 403 { fail(key, "السيرفر رفض الطلب (403)"); return }
            let inFlight = bgWritten[key]?[i] ?? 0
            let n = countFailure(key, i, pos: st.parts[i].pos + inFlight, gentle: st.gentle)
            guard n <= st.maxRetries else { fail(key, "انقطع التنزيل"); return }
            var delay: Double = 0
            if st.gentle {
                delay = DownloadPolicy.backoff(n)
                if response?.statusCode == 429 {
                    let wait = DownloadPolicy.retryAfter(response) ?? delay
                    guard wait <= DownloadPolicy.maxRetryAfter else { fail(key, "السيرفر مشغول، حاول بعدين (429)"); return }
                    delay = max(delay, wait)
                }
            }
            q.asyncAfter(deadline: .now() + delay) { [self] in
                guard let st = states[key], i < st.parts.count, !st.parts[i].isDone else { return }
                if let resumeData {
                    transfers.backgroundPartResume(resumeData, key: key, title: st.title, icon: st.icon, part: i)
                    return
                }
                bgWritten[key]?[i] = nil
                var r = URLRequest(url: st.url)
                r.setValue("bytes=\(st.parts[i].pos)-\(st.parts[i].end)", forHTTPHeaderField: "Range")
                transfers.backgroundPart(r, key: key, title: st.title, icon: st.icon, part: i)
            }
        }
    }

    /// عند فتح التطبيق: تنزيلات متوازية انقطعت (التطبيق انسد وهي بالواجهة) تكمل
    func resumeOrphans(activeBackgroundKeys: Set<String>) {
        q.async { [self] in
            for (key, st) in states where st.paused != true && !activeBackgroundKeys.contains(key) && !running.values.contains(where: { $0.key == key }) {
                guard FileManager.default.fileExists(atPath: st.target) else { states[key] = nil; continue }
                states[key]?.inBackground = false
                if st.parts.allSatisfy(\.isDone) { finish(key); continue }
                DispatchQueue.main.async {
                    self.transfers.upsert(Job(id: key, kind: .download, title: st.title, iconURL: st.icon.flatMap(URL.init(string:)),
                                              stage: .downloading, progress: Double(st.downloaded) / Double(max(1, st.total))))
                }
                for i in st.parts.indices { launch(key, part: i) }
            }
            persist()
        }
    }
}
