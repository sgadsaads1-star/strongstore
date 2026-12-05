import CryptoKit
import Foundation
import ZIPFoundation
import Zsign

/// Overrides from the signing sheet. Empty string = keep the app's own value.
struct SignOptions {
    var bundleID = ""
    var name = ""
    var version = ""
    var removeProvision = false
}

struct SignedPackage {
    let ipaURL: URL
    let bundleID: String
    let name: String
    let version: String
    let workDir: URL
}

enum SignError: LocalizedError {
    case download(String), hashMismatch, notIPA, noApp, signFailed, noInfo, noCertificate, noSpace(Int64)

    var errorDescription: String? {
        switch self {
        case .download(let m): return "فشل التحميل: \(m)"
        case .hashMismatch: return "الملف المحمّل لا يطابق البصمة (sha256). تم إيقاف التثبيت للأمان."
        case .notIPA: return "الملف ليس IPA صالحاً."
        case .noApp: return "ما لقيت التطبيق داخل مجلد Payload."
        case .signFailed: return "فشل التوقيع. تأكد إن الشهادة والبروفايل متطابقين وغير ملغيين."
        case .noInfo: return "تعذّر قراءة معلومات التطبيق بعد التوقيع."
        case .noCertificate: return "ما عندك شهادة. أضفها من المكتبة ← شهادة."
        case .noSpace(let n): return "المساحة ما تكفي. تحتاج \(ByteCountFormatter.string(fromByteCount: n, countStyle: .file)) زيادة."
        }
    }
}

/// download → (verify sha256) → unzip → zsign → zip.
/// Everything happens on the phone; the certificate never leaves it.
final class Signer {
    enum Stage { case downloading(Double), verifying, extracting, signing, packaging }

    private let fm = FileManager.default

    func run(downloadURL: URL,
             expectedSHA256: String?,
             expectedSize: Int?,
             certificate: (p12: String, provision: String, password: String),
             options: SignOptions = SignOptions(),
             progress: @escaping (Stage) -> Void) async throws -> SignedPackage {
        let work = try Self.makeWorkDir()
        do {
            let source = work.appendingPathComponent("source.ipa")
            try await Downloader().download(downloadURL, to: source) { progress(.downloading($0)) }
            progress(.verifying)
            try Self.verify(source, sha256: expectedSHA256, size: expectedSize)
            return try await sign(source: source, in: work, certificate: certificate, options: options, progress: progress)
        } catch {
            try? fm.removeItem(at: work)
            throw error
        }
    }

    /// Sign an IPA already on the phone (library). The original file is left untouched.
    func runLocal(ipa: URL,
                  certificate: (p12: String, provision: String, password: String),
                  options: SignOptions,
                  progress: @escaping (Stage) -> Void) async throws -> SignedPackage {
        let work = try Self.makeWorkDir()
        do {
            return try await sign(source: ipa, in: work, certificate: certificate, options: options, progress: progress)
        } catch {
            try? fm.removeItem(at: work)
            throw error
        }
    }

    private func sign(source: URL, in work: URL,
                      certificate: (p12: String, provision: String, password: String),
                      options: SignOptions,
                      progress: @escaping (Stage) -> Void) async throws -> SignedPackage {
        try Self.ensureSpace(for: source)
        progress(.extracting)
        let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
        do { try fm.unzipItem(at: source, to: unpacked) } catch { throw SignError.notIPA }
        if source.deletingLastPathComponent() == work { try? fm.removeItem(at: source) }
        let app = try Self.findApp(in: unpacked)

        progress(.signing)
        let ok = await Self.zsign(app: app, cert: certificate, options: options)
        guard ok else { throw SignError.signFailed }

        progress(.packaging)
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Info.plist")) as? [String: Any],
              let bid = info["CFBundleIdentifier"] as? String else { throw SignError.noInfo }
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? app.deletingPathExtension().lastPathComponent
        let version = (info["CFBundleVersion"] as? String) ?? (info["CFBundleShortVersionString"] as? String) ?? "1.0"

        let out = work.appendingPathComponent("signed.ipa")
        try fm.zipItem(at: unpacked.appendingPathComponent("Payload"), to: out, shouldKeepParent: true,
                       compressionMethod: .deflate)
        try? fm.removeItem(at: unpacked)
        return SignedPackage(ipaURL: out, bundleID: bid, name: name, version: version, workDir: work)
    }

    /// Unpacked app + signed IPA + margin. Clears stale work folders first, then
    /// tells the user exactly how much is missing instead of "corrupt file".
    static func ensureSpace(for ipa: URL) throws {
        let size = (try? FileManager.default.attributesOfItem(atPath: ipa.path)[.size] as? NSNumber)?.int64Value ?? 0
        let needed = size * 3 + 200 * 1024 * 1024
        if freeSpace() < needed { cleanStaleWorkDirs() }
        let free = freeSpace()
        if free < needed { throw SignError.noSpace(needed - free) }
    }

    static func freeSpace() -> Int64 {
        let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? .max
    }

    /// Folders left behind when iOS killed the app mid-sign (can be >1 GB each).
    static func cleanStaleWorkDirs(olderThan age: TimeInterval = 30 * 60) {
        let tmp = FileManager.default.temporaryDirectory
        let items = (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for u in items where ["sign-", "p12check-", "import-", "dl-"].contains(where: { u.lastPathComponent.hasPrefix($0) }) {
            let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(d) > age { try? FileManager.default.removeItem(at: u) }
        }
    }

    private static func makeWorkDir() throws -> URL {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("sign-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        return work
    }

    static func verify(_ file: URL, sha256: String?, size: Int?) throws {
        let h = try FileHandle(forReadingFrom: file)
        defer { try? h.close() }
        let magic = try h.read(upToCount: 4) ?? Data()
        guard magic == Data([0x50, 0x4B, 0x03, 0x04]) else { throw SignError.notIPA }
        if let size, size > 0,
           let actual = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue,
           actual != size { throw SignError.hashMismatch }
        guard let sha256, sha256.count == 64 else { return }
        try h.seek(toOffset: 0)
        var hasher = SHA256()
        while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard hex == sha256.lowercased() else { throw SignError.hashMismatch }
    }

    static func findApp(in dir: URL) throws -> URL {
        let payload = dir.appendingPathComponent("Payload", isDirectory: true)
        let items = (try? FileManager.default.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)) ?? []
        guard let app = items.first(where: { $0.pathExtension == "app" }) else { throw SignError.noApp }
        return app
    }

    private static func zsign(app: URL, cert: (p12: String, provision: String, password: String), options: SignOptions) async -> Bool {
        // zsign runs synchronously; the completion block must be non-nil (it is always called).
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let ok = Zsign.sign(appPath: app.path, provisionPath: cert.provision, p12Path: cert.p12,
                                    p12Password: cert.password,
                                    customIdentifier: options.bundleID, customName: options.name,
                                    customVersion: options.version,
                                    removeProvision: options.removeProvision) { _ in }
                cont.resume(returning: ok)
            }
        }
    }
}

/// URLSession download with progress, written to a known path.
final class Downloader: NSObject, URLSessionDownloadDelegate {
    private var cont: CheckedContinuation<Void, Error>?
    private var dest: URL!
    private var onProgress: ((Double) -> Void)?

    func download(_ url: URL, to dest: URL, progress: @escaping (Double) -> Void) async throws {
        guard url.scheme == "https" else { throw SignError.download("الرابط يجب أن يكون https") }
        self.dest = dest
        self.onProgress = progress
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            self.cont = c
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten w: Int64, totalBytesExpectedToWrite t: Int64) {
        if t > 0 { onProgress?(Double(w) / Double(t)) }
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let code = (downloadTask.response as? HTTPURLResponse)?.statusCode, code != 200 {
            finish(SignError.download("HTTP \(code)")); return
        }
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
            finish(nil)
        } catch { finish(error) }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(SignError.download(error.localizedDescription)) }
    }

    private func finish(_ error: Error?) {
        guard let c = cont else { return }
        cont = nil
        if let error { c.resume(throwing: error) } else { c.resume() }
    }
}
