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
        case .downloading: return "جارٍ التنزيل \(Int(progress * 100))٪"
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
    var isInstalling: Bool { if case .installing = stage { return true }; return false }
}

/// معلومات المهمة تنحفظ داخل taskDescription حتى ترجع حتى لو النظام سكّر التطبيق
private struct TaskMeta: Codable {
    var key: String
    var kind: Job.Kind
    var title: String
    var icon: String?
    var body: String?      // ملف جسم الرفع (للحذف بعدين)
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
    private var responseData: [Int: Data] = [:]
    private var lastReport: [Int: (Double, TimeInterval)] = [:]

    lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        c.sessionSendsLaunchEvents = true
        c.isDiscretionary = false
        c.allowsCellularAccess = true
        c.allowsExpensiveNetworkAccess = true
        c.allowsConstrainedNetworkAccess = true
        c.httpMaximumConnectionsPerHost = 6
        c.timeoutIntervalForResource = 60 * 60 * 6
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    /// يرجّع المهام اللي جانت شغالة قبل ما ينسد التطبيق
    func restore() {
        session.getAllTasks { tasks in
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
        let task = session.downloadTask(with: url)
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

    func cancel(_ key: String) {
        session.getAllTasks { tasks in
            tasks.filter { Self.meta($0)?.key == key }.forEach { $0.cancel() }
        }
        dismiss(key)
    }

    func dismiss(_ key: String) { jobs.removeAll { $0.id == key } }
    func clearFinished() { jobs.removeAll { !$0.isRunning } }

    func update(_ key: String, _ f: (inout Job) -> Void) {
        if let i = jobs.firstIndex(where: { $0.id == key }) { f(&jobs[i]) }
    }
    func upsert(_ j: Job) {
        if let i = jobs.firstIndex(where: { $0.id == j.id }) { jobs[i] = j } else { jobs.insert(j, at: 0) }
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
        let last = lastReport[task.taskIdentifier] ?? (-1, 0)
        let should = fraction >= 1 || (fraction - last.0 >= 0.01 && now - last.1 >= 0.12)
        if should { lastReport[task.taskIdentifier] = (fraction, now) }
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
        guard totalBytesExpectedToWrite > 0 else { return }
        report(downloadTask, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let meta = Self.meta(downloadTask) else { return }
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
            DispatchQueue.main.async {
                Notifier.post(title: meta.title, body: "اكتمل التنزيل وأُضيف إلى المكتبة")
                if let h = self.onDownloaded { h(meta.key, dest) }
                else { self.savePending(Finished(key: meta.key, path: dest.path, title: meta.title)) }
            }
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
        lastReport.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        if let body = meta.body { try? FileManager.default.removeItem(atPath: body) }
        if let error {
            if (error as NSError).code == NSURLErrorCancelled { return }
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
        completionHandler()
    }
}
