import Foundation
import SwiftUI
import UIKit
import UserNotifications

/// عملية تنزيل أو توقيع ظاهرة بالواجهة
struct Job: Identifiable, Equatable {
    enum Kind: String, Codable { case download, sign }
    enum Stage: Equatable { case waiting, downloading, preparing, uploading, signing, done, failed(String), installing(String), installFailed(String) }
    let id: String
    var kind: Kind
    var title: String
    var iconURL: URL?
    var stage: Stage
    var progress: Double = 0
    /// IPA الموقّع على الجهاز (جاهز للتثبيت Semi-Local)
    var signedFile: URL?

    var label: String {
        switch stage {
        case .waiting: return "بالانتظار…"
        case .downloading:
            if progress == 0, let mb = downloadedMB, mb > 0 { return String(format: "جارٍ التنزيل %.1f م.ب", mb) }
            return "جارٍ التنزيل \(Int(progress * 100))٪"
        case .preparing: return "جارٍ تجهيز التطبيق…"
        case .uploading: return "جارٍ التجهيز \(Int(progress * 100))٪"
        case .signing: return signingNote ?? "جارٍ التوقيع…"
        case .done: return signedFile == nil ? "أُضيف إلى المكتبة" : "تم التوقيع — جاهز للتثبيت"
        case .failed(let m), .installFailed(let m): return m
        case .installing(let m): return m
        }
    }
    var isRunning: Bool { [.waiting, .downloading, .preparing, .uploading, .signing].contains(stage) }
    /// مرحلة التوقيع على الجهاز (فك، تجهيز، توقيع، ضغط)
    var signingNote: String?
    /// لما الحجم الكلي غير معروف
    var downloadedMB: Double?
    var isInstalling: Bool { if case .installing = stage { return true }; return false }
}

/// معلومات المهمة تنحفظ داخل taskDescription حتى ترجع حتى لو النظام سكّر التطبيق
private struct TaskMeta: Codable {
    var key: String
    var kind: Job.Kind
    var title: String
    var icon: String?
    var body: String?      // ملف جسم الرفع (للحذف بعدين)
    var part: Int?         // جزء من تنزيل متوازي (ParallelDownloads)
}

/// تنزيل ورفع بالخلفية (URLSession background) — يكمل حتى لو طلعت من التطبيق
final class TransferCenter: NSObject, ObservableObject {
    static let shared = TransferCenter()
    static let identifier = "com.ipastrong.sign.transfers"

    @Published private(set) var jobs: [Job] = []
    var backgroundCompletion: (() -> Void)?

    /// تُضبط من AppModel
    /// تُضبط من AppModel. إذا وصل حدث قبل ما تنضبط (التطبيق انفتح بالخلفية) ينحفظ ويتسلّم لاحقاً.
    var onDownloaded: ((String, URL) -> Void)? { didSet { flushPending() } }
    var onSignResponse: ((String, Data, Int) -> Void)? { didSet { flushPending() } }

    /// تنزيلات خلصت والتطبيق مسكّر — محفوظة على القرص حتى ما تضيع
    private struct Finished: Codable { var key: String; var path: String; var title: String }
    private static let pendingKey = "pendingFinishedDownloads"
    private var pendingSigns: [(String, Data, Int)] = []

    private func savePending(_ f: Finished) {
        var list = (UserDefaults.standard.data(forKey: Self.pendingKey)).flatMap { try? JSONDecoder().decode([Finished].self, from: $0) } ?? []
        list.append(f)
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: Self.pendingKey)
    }
    private func flushPending() {
        DispatchQueue.main.async {
            if let handler = self.onDownloaded,
               let data = UserDefaults.standard.data(forKey: Self.pendingKey),
               let list = try? JSONDecoder().decode([Finished].self, from: data), !list.isEmpty {
                UserDefaults.standard.removeObject(forKey: Self.pendingKey)
                for f in list where FileManager.default.fileExists(atPath: f.path) {
                    if self.job(f.key) == nil { self.upsert(Job(id: f.key, kind: .download, title: f.title, iconURL: nil, stage: .downloading, progress: 1)) }
                    handler(f.key, URL(fileURLWithPath: f.path))
                }
            }
            if let handler = self.onSignResponse, !self.pendingSigns.isEmpty {
                let list = self.pendingSigns; self.pendingSigns = []
                for (k, d, st) in list { handler(k, d, st) }
            }
        }
    }

    private let lock = NSLock()
    /// محاولات الاستئناف لكل تنزيل باتصال واحد
    fileprivate var singleRetries: [String: Int] = [:]
    private var responseData: [Int: Data] = [:]
    private var lastReport: [ObjectIdentifier: (Double, TimeInterval)] = [:]
    /// مهام عادية انلغت لأنها انتقلت لجلسة الخلفية (مو خطأ)
    private var handedOff = Set<ObjectIdentifier>()

    lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        c.sessionSendsLaunchEvents = true
        c.isDiscretionary = false
        c.allowsCellularAccess = true
        c.allowsExpensiveNetworkAccess = true
        c.allowsConstrainedNetworkAccess = true
        c.httpMaximumConnectionsPerHost = 8
        c.timeoutIntervalForResource = 60 * 60 * 6
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    /// جلسة عادية للتنزيل والتطبيق مفتوح: تبدأ فوراً وتعطي تقدّم مباشر.
    /// جلسة الخلفية أحياناً تتأخر بالبدء وتبقى على ٠٪ والتطبيق قدامك.
    lazy var foreground: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 60 * 60 * 6
        c.httpMaximumConnectionsPerHost = 6
        c.waitsForConnectivity = true
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    private var handoffObserver: NSObjectProtocol?

    /// لما التطبيق يروح للخلفية: التنزيلات العادية تنتقل لجلسة الخلفية من نفس النقطة (resume data)
    func observeBackgroundHandoff() {
        guard handoffObserver == nil else { return }
        // willResignActive: ننقل قبل ما يصير التطبيق بالخلفية، وإلا iOS يأجّل التنزيل
        handoffObserver = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.moveForegroundDownloadsToBackground()
        }
    }

    private func moveForegroundDownloadsToBackground() {
        // التطبيق يبقى شغال (KeepAlive): التنزيل المباشر يكمل بسرعته
        if KeepAlive.shared.isActive { return }
        let bg = BackgroundTime.begin("download-handoff")
        foreground.getAllTasks { tasks in
            let downloads = tasks.compactMap { $0 as? URLSessionDownloadTask }.filter { $0.state == .running }
            guard !downloads.isEmpty else { BackgroundTime.end(bg); return }
            let group = DispatchGroup()
            for t in downloads {
                group.enter()
                let desc = t.taskDescription, url = t.originalRequest?.url
                self.lock.lock(); self.handedOff.insert(ObjectIdentifier(t)); self.lock.unlock()
                t.cancel { data in
                    let next: URLSessionDownloadTask?
                    if let data { next = self.session.downloadTask(withResumeData: data) }
                    else if let url { next = self.session.downloadTask(with: url) }
                    else { next = nil }
                    next?.taskDescription = desc
                    next?.resume()
                    group.leave()
                }
            }
            group.notify(queue: .main) { BackgroundTime.end(bg) }
        }
    }

    /// يرجّع المهام اللي جانت شغالة قبل ما ينسد التطبيق
    func restore() {
        session.getAllTasks { tasks in
            // تنزيلات متوازية: الأجزاء اللي بجلسة الخلفية تكمل وحدها، والباقي (انقطع والتطبيق مفتوح) يكمل هنا
            let bgKeys = Set(tasks.compactMap { t -> String? in
                guard let m = Self.meta(t), m.part != nil else { return nil }; return m.key
            })
            ParallelDownloads.shared.resumeOrphans(activeBackgroundKeys: bgKeys)
            let restored: [Job] = tasks.compactMap { t in
                guard let meta = Self.meta(t) else { return nil }
                return Job(id: meta.key, kind: meta.kind, title: meta.title, iconURL: meta.icon.flatMap(URL.init(string:)),
                           stage: meta.kind == .download ? .downloading : .uploading, progress: t.progress.fractionCompleted)
            }
            DispatchQueue.main.async {
                for j in restored where !self.jobs.contains(where: { $0.id == j.id }) { self.jobs.append(j) }
            }
        }
    }

    // MARK: واجهة عامة (من الـ main thread)

    func job(_ key: String) -> Job? { jobs.first { $0.id == key } }
    func isRunning(_ key: String) -> Bool { job(key)?.isRunning == true }

    func download(_ url: URL, key: String, title: String, icon: URL?) {
        guard !isRunning(key) else { return }
        upsert(Job(id: key, kind: .download, title: title, iconURL: icon, stage: .waiting))
        Notifier.requestPermission()
        // والتطبيق ظاهر (حتى لو فوقه تنبيه أو مركز التحكم): تنزيل متوازي إذا السيرفر يدعمه، وإلا اتصال واحد
        if UIApplication.shared.applicationState != .background {
            ParallelDownloads.shared.start(url, key: key, title: title, icon: icon) { [weak self] in
                self?.singleDownload(url, key: key, title: title, icon: icon)
            }
        } else {
            singleDownload(url, key: key, title: title, icon: icon)
        }
    }

    /// تنزيل باتصال واحد (السيرفر ما يدعم Range، أو الملف صغير، أو التطبيق بالخلفية)
    func singleDownload(_ url: URL, key: String, title: String, icon: URL?) {
        observeBackgroundHandoff()
        let active = UIApplication.shared.applicationState == .active
        let task = (active ? foreground : session).downloadTask(with: url)
        task.taskDescription = Self.encode(TaskMeta(key: key, kind: .download, title: title, icon: icon?.absoluteString))
        task.priority = URLSessionTask.highPriority
        task.resume()
        Notifier.requestPermission()
    }

    func upload(_ request: URLRequest, body: URL, key: String, title: String, icon: URL?) {
        upsert(Job(id: key, kind: .sign, title: title, iconURL: icon, stage: .uploading))
        let task = session.uploadTask(with: request, fromFile: body)
        task.taskDescription = Self.encode(TaskMeta(key: key, kind: .sign, title: title, icon: icon?.absoluteString, body: body.path))
        task.priority = URLSessionTask.highPriority
        task.resume()
        Notifier.requestPermission()
    }

    /// هل اكو أجزاء لهذا التنزيل شغالة بجلسة الخلفية؟ (الجواب على main)
    func hasBackgroundParts(_ key: String, _ done: @escaping (Bool) -> Void) {
        session.getAllTasks { tasks in
            let has = tasks.contains { Self.meta($0)?.key == key && Self.meta($0)?.part != nil && $0.state == .running }
            DispatchQueue.main.async { done(has) }
        }
    }

    /// تنزيل متوازي وقف مؤقتاً: نوقف أجزاءه اللي بجلسة الخلفية (يكمل بعدين من النقطة المحفوظة)
    func cancelBackgroundParts(_ key: String) {
        session.getAllTasks { tasks in
            tasks.filter { Self.meta($0)?.key == key && Self.meta($0)?.part != nil }.forEach { $0.cancel() }
        }
    }

    /// جزء من تنزيل متوازي ينتقل لجلسة الخلفية
    func backgroundPart(_ request: URLRequest, key: String, title: String, icon: String?, part: Int) {
        let task = session.downloadTask(with: request)
        task.taskDescription = Self.encode(TaskMeta(key: key, kind: .download, title: title, icon: icon, part: part))
        task.priority = URLSessionTask.highPriority
        task.resume()
    }

    /// جزء متوازي يكمل من resume data
    func backgroundPartResume(_ data: Data, key: String, title: String, icon: String?, part: Int) {
        let task = session.downloadTask(withResumeData: data)
        task.taskDescription = Self.encode(TaskMeta(key: key, kind: .download, title: title, icon: icon, part: part))
        task.priority = URLSessionTask.highPriority
        task.resume()
    }

    /// تنزيل خلص (عادي أو متوازي): يتسلّمه AppModel، أو ينحفظ لحد ما ينفتح التطبيق
    func deliverDownload(key: String, title: String, file: URL) {
        Notifier.post(title: title, body: "اكتمل التنزيل")
        if key.hasSuffix("-dl") { ActivityLog.shared.record(.downloaded, key: key, title: title, icon: job(key)?.iconURL) }
        if let h = onDownloaded { h(key, file) }
        else { savePending(Finished(key: key, path: file.path, title: title)) }
    }

    func cancel(_ key: String) {
        ParallelDownloads.shared.cancel(key)
        for s in [session, foreground] {
            s.getAllTasks { tasks in
                tasks.filter { Self.meta($0)?.key == key }.forEach { $0.cancel() }
            }
        }
        dismiss(key)
    }

    func dismiss(_ key: String) { jobs.removeAll { $0.id == key } }
    func clearFinished() { jobs.removeAll { !$0.isRunning } }

    func update(_ key: String, _ f: (inout Job) -> Void) {
        if let i = jobs.firstIndex(where: { $0.id == key }) {
            let old = jobs[i].stage
            f(&jobs[i])
            ActivityLog.shared.stageChanged(from: old, to: jobs[i])
        }
    }
    func upsert(_ j: Job) {
        let old = job(j.id)?.stage
        if let i = jobs.firstIndex(where: { $0.id == j.id }) { jobs[i] = j } else { jobs.insert(j, at: 0) }
        ActivityLog.shared.stageChanged(from: old, to: j)
    }

    // MARK: أدوات
    private static func encode(_ m: TaskMeta) -> String? { (try? JSONEncoder().encode(m)).flatMap { String(data: $0, encoding: .utf8) } }
    private static func meta(_ t: URLSessionTask) -> TaskMeta? {
        guard let s = t.taskDescription, let d = s.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(TaskMeta.self, from: d)
    }

    /// تحديث التقدّم بحد أقصى ~8 مرات بالثانية (هذا اللي جان يسبب التقطيع)
    private func report(_ task: URLSessionTask, _ fraction: Double) {
        guard let meta = Self.meta(task) else { return }
        let now = Date().timeIntervalSince1970
        lock.lock()
        let last = lastReport[ObjectIdentifier(task)] ?? (-1, 0)
        let should = fraction >= 1 || (fraction - last.0 >= 0.01 && now - last.1 >= 0.12)
        if should { lastReport[ObjectIdentifier(task)] = (fraction, now) }
        lock.unlock()
        guard should else { return }
        DispatchQueue.main.async {
            self.update(meta.key) {
                $0.progress = fraction
                if meta.kind == .download { $0.stage = .downloading }
                else { $0.stage = fraction >= 0.999 ? .signing : .uploading }
            }
        }
    }
}

extension TransferCenter: URLSessionDownloadDelegate, URLSessionDataDelegate {
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        // جزء من تنزيل متوازي: التقدّم ينجمع مع باقي الأجزاء
        if let meta = Self.meta(downloadTask), let part = meta.part {
            ParallelDownloads.shared.backgroundProgress(key: meta.key, part: part, written: totalBytesWritten)
            return
        }
        guard totalBytesExpectedToWrite > 0 else {
            // السيرفر ما يرسل الحجم: نعرض الميغابايتات بدل نسبة ثابتة على ٠٪
            guard let meta = Self.meta(downloadTask) else { return }
            let mb = Double(totalBytesWritten) / 1_048_576
            DispatchQueue.main.async { self.update(meta.key) { $0.stage = .downloading; $0.downloadedMB = mb } }
            return
        }
        report(downloadTask, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let meta = Self.meta(downloadTask) else { return }
        if meta.part == nil { lock.lock(); singleRetries[meta.key] = nil; lock.unlock() }
        if let part = meta.part {
            ParallelDownloads.shared.backgroundPartFinished(key: meta.key, part: part, file: location, response: downloadTask.response)
            return
        }
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            DispatchQueue.main.async { self.update(meta.key) { $0.stage = .failed("حدث خطأ في التنزيل (\(http.statusCode))") } }
            return
        }
        // لازم ننقل الملف قبل ما ترجع هذي الدالة، وإلا النظام يحذفه
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Incoming", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(UUID().uuidString + ".ipa")
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            DispatchQueue.main.async { self.deliverDownload(key: meta.key, title: meta.title, file: dest) }
        } catch {
            DispatchQueue.main.async { self.update(meta.key) { $0.stage = .failed("تعذّر حفظ الملف") } }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        report(task, Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock(); responseData[dataTask.taskIdentifier, default: Data()].append(data); lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let meta = Self.meta(task) else { return }
        lock.lock()
        let data = responseData.removeValue(forKey: task.taskIdentifier) ?? Data()
        lastReport.removeValue(forKey: ObjectIdentifier(task))
        let movedToBackground = session !== self.session && handedOff.remove(ObjectIdentifier(task)) != nil
        lock.unlock()
        if movedToBackground { return }
        if let body = meta.body { try? FileManager.default.removeItem(atPath: body) }
        if let part = meta.part {
            if let error, (error as NSError).code != NSURLErrorCancelled {
                // iOS يعطي resume data: الجزء يكمل من نفس النقطة بدل ما يبدي من جديد
                let rd = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
                ParallelDownloads.shared.backgroundPartFailed(key: meta.key, part: part, resumeData: rd, response: task.response as? HTTPURLResponse)
            }
            return
        }
        if let error {
            if (error as NSError).code == NSURLErrorCancelled { return }
            // النت انقطع: نكمل من نفس النقطة (resume data) بعد شوي، بدل ما يرجع التنزيل من الصفر
            if meta.kind == .download, retrySingle(meta, task: task, session: session, error: error as NSError) { return }
            let msg = (error as NSError).code == NSURLErrorTimedOut ? "انتهت مهلة الاتصال. أعد المحاولة." : "فشل الاتصال: \(error.localizedDescription)"
            DispatchQueue.main.async {
                self.update(meta.key) { $0.stage = .failed(msg) }
                Notifier.post(title: meta.title, body: msg)
            }
            return
        }
        if meta.kind == .sign {
            let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async {
                if let h = self.onSignResponse { h(meta.key, data, status) } else { self.pendingSigns.append((meta.key, data, status)) }
            }
        }
    }

    private static let transientCodes: Set<Int> = [
        NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet,
        NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed,
        NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff, NSURLErrorCallIsActive,
        NSURLErrorBackgroundSessionWasDisconnected,
    ]

    /// يرجّع true إذا انجدولت محاولة ثانية
    private func retrySingle(_ meta: TaskMeta, task: URLSessionTask, session: URLSession, error: NSError) -> Bool {
        guard error.domain == NSURLErrorDomain, Self.transientCodes.contains(error.code),
              let url = task.originalRequest?.url else { return false }
        let gentle = DownloadPolicy.isGentle(url)
        lock.lock()
        let n = (singleRetries[meta.key] ?? 0) + 1
        singleRetries[meta.key] = n
        lock.unlock()
        let maxN = gentle ? DownloadPolicy.gentleRetries : 8
        guard n <= maxN else {
            lock.lock(); singleRetries[meta.key] = nil; lock.unlock()
            return false
        }
        // بدون نت أصلاً: ننتظر أطول. سيرفرات iKiraPlus: انتظار متزايد مع عشوائية
        let delay = gentle ? DownloadPolicy.backoff(n) : min(30, pow(2, Double(n)))
        let resumeData = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.job(meta.key) != nil else { return }   // المستخدم لغى التنزيل
            let t = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
            t.taskDescription = Self.encode(meta)
            t.priority = URLSessionTask.highPriority
            t.resume()
        }
        return true
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            self.backgroundCompletion?()
            self.backgroundCompletion = nil
        }
    }
}

// MARK: - الإشعارات

enum Notifier {
    static func requestPermission() {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "uiTest") { return } // فحص المحاكي: بدون تنبيه يغطي الشاشة
        #endif
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
    static func post(title: String, body: String, installKey: String? = nil, file: URL? = nil) {
        guard UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        if let installKey, let file { c.userInfo = ["installKey": installKey, "file": file.path] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}

/// يستقبل أحداث التنزيل بالخلفية والضغط على الإشعار
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        UpdateWatcher.register()
        _ = TransferCenter.shared.session
        return true
    }
    /// إظهار الإشعارات حتى لو التطبيق مفتوح
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == TransferCenter.identifier else { completionHandler(); return }
        TransferCenter.shared.backgroundCompletion = completionHandler
        _ = TransferCenter.shared.session
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let key = info["installKey"] as? String, let path = info["file"] as? String {
            Task { @MainActor in await InstallCenter.shared.install(key: key, signedIPA: URL(fileURLWithPath: path)) }
        }
        // إشعار تطبيق جديد أو تحديث: يفتح صفحته (أو قسم الإشعارات)
        NotificationRouter.handle(info)
        completionHandler()
    }
}
