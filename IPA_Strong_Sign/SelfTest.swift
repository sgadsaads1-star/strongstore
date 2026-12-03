#if DEBUG
import Foundation
import CryptoKit
import UIKit

/// فحص تلقائي بنسخة Debug بس (يشتغل من GitHub Actions على المحاكي):
/// `-selfTestDownload <رابط>` ينزّل الملف بالتنزيل المتوازي ويكتب نتيجته (الحجم، SHA-256، الوقت، عدد القطع)
/// بملف Documents/selftest-download.json حتى الـ workflow يقارنها بالملف الأصلي.
enum SelfTest {
    static var resultURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("selftest-download.json")
    }

    /// سطر بالسجل (يطلع بـ `log show` بالـ workflow)
    static func log(_ text: String) { NSLog("[SelfTest] %@", text) }

    @MainActor static func startIfRequested() {
        guard let raw = UserDefaults.standard.string(forKey: "selfTestDownload"), let url = URL(string: raw) else { return }
        try? FileManager.default.removeItem(at: resultURL)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            log("start state=\(UIApplication.shared.applicationState.rawValue) url=\(url.absoluteString)")
            TransferCenter.shared.download(url, key: "selftest-\(Int(Date().timeIntervalSince1970))", title: "SelfTest", icon: nil)
        }
    }

    static func parallelFinished(file: URL, state: ParallelDownloads.State) {
        let seconds = Date().timeIntervalSince(state.started ?? Date())
        var hasher = SHA256()
        var bytes: Int64 = 0
        if let h = try? FileHandle(forReadingFrom: file) {
            while let c = try? h.read(upToCount: 4 << 20), !c.isEmpty { hasher.update(data: c); bytes += Int64(c.count) }
            try? h.close()
        }
        let sha = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let out: [String: Any] = ["mode": "parallel", "connections": ParallelDownloads.maxConnections,
                                  "stealMB": ParallelDownloads.minStealSize >> 20, "bytes": bytes, "expected": state.total, "sha256": sha,
                                  "seconds": seconds, "parts": state.parts.count,
                                  "mbps": seconds > 0 ? Double(bytes) * 8 / seconds / 1_000_000 : 0]
        log("finished bytes=\(bytes) parts=\(state.parts.count) seconds=\(seconds)")
        if let d = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: resultURL, options: .atomic)
        }
    }
}
#endif
