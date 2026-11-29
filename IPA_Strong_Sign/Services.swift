import Foundation
import Security
import UIKit
import ZIPFoundation

enum AppError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
}

// MARK: - قراءة ملف IPA (الاسم، Bundle ID، الإصدار، الأيقونة)

struct IPAInfo {
    var name: String
    var bundleID: String
    var version: String
    var icon: Data?
}

enum IPAReader {
    static func read(_ url: URL) throws -> IPAInfo {
        let archive: Archive
        do { archive = try Archive(url: url, accessMode: .read) } catch { throw AppError.message("الملف مو IPA صالح.") }

        var plistEntry: Entry?
        var entries: [Entry] = []
        for e in archive {
            entries.append(e)
            let parts = e.path.split(separator: "/")
            if plistEntry == nil, parts.count == 3, parts[0] == "Payload", parts[1].hasSuffix(".app"), parts[2] == "Info.plist" { plistEntry = e }
        }
        guard let plistEntry else { throw AppError.message("ما لكينا Info.plist داخل الملف.") }

        var data = Data()
        _ = try archive.extract(plistEntry) { data.append($0) }
        guard let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw AppError.message("تعذّرت قراءة معلومات التطبيق.")
        }
        let name = (dict["CFBundleDisplayName"] as? String) ?? (dict["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let bundle = (dict["CFBundleIdentifier"] as? String) ?? ""
        let version = (dict["CFBundleShortVersionString"] as? String) ?? (dict["CFBundleVersion"] as? String) ?? "1.0"

        // أسماء ملفات الأيقونة
        var iconNames: [String] = []
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            if let icons = dict[key] as? [String: Any], let primary = icons["CFBundlePrimaryIcon"] as? [String: Any] {
                iconNames += (primary["CFBundleIconFiles"] as? [String]) ?? []
                if let n = primary["CFBundleIconName"] as? String { iconNames.append(n) }
            }
        }
        iconNames += (dict["CFBundleIconFiles"] as? [String]) ?? []
        if let f = dict["CFBundleIconFile"] as? String { iconNames.append(f) }
        if iconNames.isEmpty { iconNames = ["AppIcon", "Icon"] }

        let appDir = String(plistEntry.path.dropLast("Info.plist".count))
        let candidates = entries.filter { e in
            guard e.path.hasPrefix(appDir), e.path.lowercased().hasSuffix(".png") else { return false }
            let file = String(e.path.dropFirst(appDir.count))
            guard !file.contains("/") else { return false }
            return iconNames.contains { file.hasPrefix($0.replacingOccurrences(of: ".png", with: "")) }
        }
        var icon: Data?
        if let best = candidates.max(by: { Int64($0.uncompressedSize) < Int64($1.uncompressedSize) }) {
            var d = Data()
            if (try? archive.extract(best) { d.append($0) }) != nil, UIImage(data: d) != nil { icon = d }
        }
        return IPAInfo(name: name, bundleID: bundle, version: version, icon: icon)
    }
}

// MARK: - قراءة ملف mobileprovision

struct ProvisionInfo {
    var name: String
    var team: String
    var expires: Date?
    var devices: Int
    var allDevices: Bool
    var appIDPrefix: String
}

enum ProvisionParser {
    static func parse(_ data: Data) throws -> ProvisionInfo {
        guard let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else {
            throw AppError.message("ملف mobileprovision غير صالح.")
        }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let dict = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            throw AppError.message("تعذّرت قراءة ملف mobileprovision.")
        }
        let team = (dict["TeamName"] as? String) ?? ((dict["TeamIdentifier"] as? [String])?.first ?? "")
        let ent = dict["Entitlements"] as? [String: Any]
        let appID = (ent?["application-identifier"] as? String) ?? ""
        return ProvisionInfo(
            name: (dict["Name"] as? String) ?? "شهادة",
            team: team,
            expires: dict["ExpirationDate"] as? Date,
            devices: (dict["ProvisionedDevices"] as? [String])?.count ?? 0,
            allDevices: (dict["ProvisionsAllDevices"] as? Bool) ?? false,
            appIDPrefix: appID.components(separatedBy: ".").first ?? ""
        )
    }
}

// MARK: - التحقق من كلمة مرور p12

enum P12Validator {
    static func check(_ data: Data, password: String) throws {
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, [kSecImportExportPassphrase as String: password] as CFDictionary, &items)
        switch status {
        case errSecSuccess: return
        case errSecAuthFailed: throw AppError.message("كلمة مرور ملف p12 غلط.")
        default: throw AppError.message("ملف p12 غير صالح (رمز \(status)).")
        }
    }
}

// MARK: - Keychain لكلمات مرور الشهادات

enum Keychain {
    private static let service = "com.ipastrong.sign.p12"
    static func set(_ value: String, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
    static func get(_ key: String) -> String {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
    static func delete(_ key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
    }
}

// MARK: - تنزيل/رفع مع نسبة التقدم

final class Transfer: NSObject {
    private var observation: NSKeyValueObservation?

    /// تنزيل ملف لمكان مؤقت مع التقدّم
    func download(_ url: URL, progress: @escaping (Double) -> Void) async throws -> URL {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            let task = URLSession.shared.downloadTask(with: url) { tmp, response, error in
                if let error { cont.resume(throwing: error); return }
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    cont.resume(throwing: AppError.message("السيرفر رجّع خطأ \(http.statusCode).")); return
                }
                guard let tmp else { cont.resume(throwing: AppError.message("فشل التنزيل.")); return }
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ipa")
                do { try FileManager.default.moveItem(at: tmp, to: dest); cont.resume(returning: dest) } catch { cont.resume(throwing: error) }
            }
            observation = task.progress.observe(\.fractionCompleted) { p, _ in
                let v = p.fractionCompleted
                DispatchQueue.main.async { progress(v) }
            }
            task.resume()
        }
    }

    /// رفع ملف (multipart جاهز) مع التقدّم
    func upload(_ request: URLRequest, file: URL, progress: @escaping (Double) -> Void) async throws -> (Data, HTTPURLResponse) {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data, HTTPURLResponse), Error>) in
            let task = URLSession.shared.uploadTask(with: request, fromFile: file) { data, response, error in
                if let error { cont.resume(throwing: error); return }
                guard let http = response as? HTTPURLResponse else { cont.resume(throwing: AppError.message("رد غير متوقع من السيرفر.")); return }
                cont.resume(returning: (data ?? Data(), http))
            }
            observation = task.progress.observe(\.fractionCompleted) { p, _ in
                let v = p.fractionCompleted
                DispatchQueue.main.async { progress(v) }
            }
            task.resume()
        }
    }
}

// MARK: - التوقيع عبر خدمة التوقيع (signing-service)

enum SignSource {
    case remote(URL)      // السيرفر يجلب IPA من الرابط بنفسه
    case local(URL)       // نرفع الملف من الجهاز
}

struct SignRequest {
    var source: SignSource
    var bundleID: String
    var version: String
    var title: String
    var p12: URL
    var profile: URL
    var password: String
}

enum Signer {
    /// يبني جسم multipart بملف مؤقت (حتى ما ينحمّل IPA كامل بالذاكرة)
    static func buildBody(_ r: SignRequest, boundary: String) throws -> URL {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("sign-\(UUID().uuidString).body")
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let h = try FileHandle(forWritingTo: out)
        defer { try? h.close() }
        func write(_ s: String) { h.write(Data(s.utf8)) }
        func field(_ name: String, _ value: String) {
            write("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        func file(_ name: String, _ filename: String, _ url: URL) throws {
            write("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\nContent-Type: application/octet-stream\r\n\r\n")
            let r = try FileHandle(forReadingFrom: url)
            defer { try? r.close() }
            while true {
                let chunk = r.readData(ofLength: 4 << 20)
                if chunk.isEmpty { break }
                h.write(chunk)
            }
            write("\r\n")
        }
        field("bundleId", r.bundleID)
        field("version", r.version)
        field("title", r.title)
        field("password", r.password)
        try file("p12", "cert.p12", r.p12)
        try file("profile", "profile.mobileprovision", r.profile)
        switch r.source {
        case .remote(let u): field("ipaUrl", u.absoluteString)
        case .local(let u): try file("ipa", "app.ipa", u)
        }
        write("--\(boundary)--\r\n")
        return out
    }

    static func reason(_ code: String) -> String {
        switch code {
        case "missing_files": return "ملفات الشهادة ناقصة."
        case "missing_bundle_id": return "Bundle ID ناقص."
        case "bad_ipa_url": return "رابط التطبيق غير مقبول."
        case "ipa_fetch_failed": return "السيرفر ما كدر ينزّل التطبيق من الرابط."
        case "file_too_large": return "حجم الملف أكبر من المسموح."
        case "not_an_ipa": return "الملف مو IPA."
        case "sign_failed": return "فشل التوقيع. تأكد من الشهادة وكلمة المرور."
        default: return "خطأ بالسيرفر (\(code))."
        }
    }

    /// يرجّع رابط manifest للتثبيت
    static func sign(_ r: SignRequest, server: String, progress: @escaping (Double) -> Void) async throws -> URL {
        guard let base = URL(string: server.trimmingCharacters(in: .whitespaces)), base.scheme == "https" else {
            throw AppError.message("رابط سيرفر التوقيع غير صالح. عدّله من الإعدادات.")
        }
        let boundary = "IPAStrong-\(UUID().uuidString)"
        let body = try buildBody(r, boundary: boundary)
        defer { try? FileManager.default.removeItem(at: body) }
        var req = URLRequest(url: base.appendingPathComponent("sign"))
        req.httpMethod = "POST"
        req.timeoutInterval = 600
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, http) = try await Transfer().upload(req, file: body, progress: progress)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if http.statusCode == 200, json?["ok"] as? Bool == true, let s = json?["manifestURL"] as? String, let u = URL(string: s) { return u }
        throw AppError.message(reason((json?["reason"] as? String) ?? "http_\(http.statusCode)"))
    }

    static func installURL(_ manifest: URL) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed; allowed.remove(charactersIn: ":/?&=")
        let enc = manifest.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) ?? manifest.absoluteString
        return URL(string: "itms-services://?action=download-manifest&url=" + enc)
    }
}
