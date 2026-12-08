import Foundation
import UIKit
import UserNotifications

/// Downloads an IPA to a known path.
///
/// Uses a background URLSession, so iOS keeps downloading while StrongStore is in the
/// background or suspended. If the connection drops, the download continues from where it
/// stopped (resume data) instead of starting from zero.
final class Downloader {
    func download(_ url: URL, to dest: URL, progress: @escaping (Double) -> Void) async throws {
        guard url.scheme == "https" else { throw SignError.download("الرابط يجب أن يكون https") }
        try await BackgroundDownloads.shared.download(url, to: dest, progress: progress)
    }
}

final class BackgroundDownloads: NSObject, URLSessionDownloadDelegate {
    static let shared = BackgroundDownloads()
    static let identifier = (Bundle.main.bundleIdentifier ?? "strongstore") + ".downloads"

    /// Set by the app delegate when iOS relaunches the app for finished background transfers.
    var backgroundCompletion: (() -> Void)?

    private struct Job {
        let url: URL
        let dest: URL
        let progress: (Double) -> Void
        let cont: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var jobs: [Int: Job] = [:]
    private let maxAttempts = 8
    private let fm = FileManager.default

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        c.isDiscretionary = false            // start now, don't wait for Wi-Fi/charging
        c.sessionSendsLaunchEvents = true    // wake the app when a download finishes
        c.allowsCellularAccess = true
        c.allowsExpensiveNetworkAccess = true
        c.allowsConstrainedNetworkAccess = true
        c.timeoutIntervalForRequest = 120
        c.timeoutIntervalForResource = 12 * 3600
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    /// Touch the session early so transfers that finished while the app was closed are delivered.
    func reconnect() { _ = session }

    func download(_ url: URL, to dest: URL, progress: @escaping (Double) -> Void) async throws {
        Self.askForNotifications()
        // Finished while the app was closed? Use it straight away.
        if let done = completedFile(for: url) {
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: done, to: dest)
            progress(1)
            return
        }
        var lastError: Error = SignError.download("تعذّر التحميل")
        for attempt in 0..<maxAttempts {
            if attempt > 0 {
                // Short pause before continuing: 2, 4, 8 … 30 seconds.
                let wait = min(30, 1 << attempt)
                try await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
            }
            do {
                try await runOnce(url, to: dest, progress: progress)
                clearResumeData(for: url)
                let active = await MainActor.run { UIApplication.shared.applicationState == .active }
                if !active { Self.notifyFinished() }
                return
            } catch {
                let ns = error as NSError
                if let data = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                    saveResumeData(data, for: url)   // continue from here next attempt
                }
                lastError = error
                if error is CancellationError || error is SignError || !Self.isRetryable(ns) { break }
            }
        }
        clearResumeData(for: url)
        throw (lastError as? SignError) ?? SignError.download(lastError.localizedDescription)
    }

    private func runOnce(_ url: URL, to dest: URL, progress: @escaping (Double) -> Void) async throws {
        // A task for this URL may still be running from before the app was closed: join it.
        let running = await session.allTasks.first {
            $0.originalRequest?.url == url && $0.state == .running
        }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            let task: URLSessionTask
            if let running {
                task = running
            } else if let data = resumeData(for: url) {
                task = session.downloadTask(withResumeData: data)
            } else {
                task = session.downloadTask(with: url)
            }
            lock.lock()
            jobs[task.taskIdentifier] = Job(url: url, dest: dest, progress: progress, cont: c)
            lock.unlock()
            if running == nil { task.resume() }
        }
    }

    private static func isRetryable(_ error: NSError) -> Bool {
        guard error.domain == NSURLErrorDomain else { return true }
        switch error.code {
        case NSURLErrorBadURL, NSURLErrorUnsupportedURL, NSURLErrorCancelled,
             NSURLErrorFileDoesNotExist, NSURLErrorNoPermissionsToReadFile,
             NSURLErrorCannotCreateFile, NSURLErrorCannotWriteToFile:
            return false
        default:
            return true   // lost connection, timeout, network change, background interruption…
        }
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten w: Int64, totalBytesExpectedToWrite t: Int64) {
        guard t > 0, let job = job(for: downloadTask) else { return }
        job.progress(Double(w) / Double(t))
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode
        if let code, !(200...299).contains(code) {
            takeJob(for: downloadTask)?.cont.resume(throwing: SignError.download("HTTP \(code)"))
            return
        }
        // The file at `location` is deleted when this method returns: move it now.
        if let job = takeJob(for: downloadTask) {
            do {
                try? fm.removeItem(at: job.dest)
                try fm.moveItem(at: location, to: job.dest)
                job.cont.resume()
            } catch {
                job.cont.resume(throwing: error)
            }
        } else if let url = downloadTask.originalRequest?.url {
            // Nobody is waiting (app was closed): keep it for the next tap on احصل.
            let keep = file(in: "completed", for: url, ext: "ipa")
            try? fm.removeItem(at: keep)
            try? fm.moveItem(at: location, to: keep)
            clearResumeData(for: url)
        }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let ns = error as NSError
        if let data = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data,
           let url = task.originalRequest?.url {
            saveResumeData(data, for: url)
        }
        takeJob(for: task)?.cont.resume(throwing: error)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            self.backgroundCompletion?()
            self.backgroundCompletion = nil
        }
    }

    // MARK: - Jobs

    private func job(for task: URLSessionTask) -> Job? {
        lock.lock(); defer { lock.unlock() }
        return jobs[task.taskIdentifier]
    }

    private func takeJob(for task: URLSessionTask) -> Job? {
        lock.lock(); defer { lock.unlock() }
        return jobs.removeValue(forKey: task.taskIdentifier)
    }

    // MARK: - Files kept between attempts and launches

    private func file(in folder: String, for url: URL, ext: String) -> URL {
        let dir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("downloads/" + folder, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = url.absoluteString.data(using: .utf8)!.base64EncodedString()
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
        return dir.appendingPathComponent(String(name.suffix(120)) + "." + ext)
    }

    private func resumeData(for url: URL) -> Data? { try? Data(contentsOf: file(in: "resume", for: url, ext: "data")) }
    private func saveResumeData(_ data: Data, for url: URL) { try? data.write(to: file(in: "resume", for: url, ext: "data")) }
    private func clearResumeData(for url: URL) { try? fm.removeItem(at: file(in: "resume", for: url, ext: "data")) }

    private func completedFile(for url: URL) -> URL? {
        let f = file(in: "completed", for: url, ext: "ipa")
        return fm.fileExists(atPath: f.path) ? f : nil
    }

    // MARK: - Notifications

    private static func askForNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private static func notifyFinished() {
        let content = UNMutableNotificationContent()
        content.title = "خلص التنزيل ✅"
        content.body = "ارجع لـ StrongStore حتى يكمل التثبيت."
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}

/// Signing is heavy work: iOS kills it if the app stays in the background.
/// After a background download finishes, wait for the user to come back first.
enum AppActivity {
    @MainActor
    static func waitUntilActive() async {
        while UIApplication.shared.applicationState != .active {
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }
}

/// Lets iOS hand finished background downloads back to the app.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundDownloads.identifier else { return completionHandler() }
        BackgroundDownloads.shared.backgroundCompletion = completionHandler
        BackgroundDownloads.shared.reconnect()
    }
}
