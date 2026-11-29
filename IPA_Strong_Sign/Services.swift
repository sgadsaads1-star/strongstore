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
        do { archive = try Archive(url: url, accessMode: .read) } catch { throw AppError.message("الملف ليس ملف IPA صالحًا.") }

        var plistEntry: Entry?
        var entries: [Entry] = []
        for e in archive {
            entries.append(e)
            let parts = e.path.split(separator: "/")
            if plistEntry == nil, parts.count == 3, parts[0] == "Payload", parts[1].hasSuffix(".app"), parts[2] == "Info.plist" { plistEntry = e }
        }
        guard let plistEntry else { throw AppError.message("لم يُعثر على Info.plist داخل الملف.") }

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
        case errSecAuthFailed: throw AppError.message("كلمة مرور ملف p12 غير صحيحة.")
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

// MARK: - خيارات التوقيع (مثل ESign)

struct SignOptions {
    var name = ""            // فارغ = بدون تغيير
    var version = ""
    var bundleID = ""
    var minOS = ""
    var enableDocs = false   // مشاركة الملفات
    var rmExtensions = false // حذف الإضافات (PlugIns)
    var rmWatch = false      // حذف تطبيق الساعة
    var rmUISD = false       // حذف قيود الأجهزة المدعومة
    var rmProvision = false  // عدم تضمين ملف البروفايل
    var weak = false
    var injections: [URL] = [] // dylib أو deb
    var icon: URL?
    var deleteAfter = false

    var needsServerV2: Bool {
        !name.isEmpty || !version.isEmpty || !bundleID.isEmpty || !minOS.isEmpty || enableDocs || rmExtensions || rmWatch || rmUISD || rmProvision || !injections.isEmpty || icon != nil
    }
}

// MARK: - التوقيع عبر خدمة التوقيع (signing-service)

enum SignSource {
    case remote(URL)      // السيرفر يجلب IPA من الرابط بنفسه (أسرع)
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
    var options = SignOptions()
}

enum Signer {
    /// يبني جسم multipart بملف مؤقت (حتى ما ينحمّل IPA كامل بالذاكرة، وحتى يشتغل الرفع بالخلفية)
    static func buildBody(_ r: SignRequest, boundary: String) throws -> URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Uploads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent("sign-\(UUID().uuidString).body")
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let h = try FileHandle(forWritingTo: out)
        defer { try? h.close() }
        func write(_ s: String) { h.write(Data(s.utf8)) }
        func field(_ name: String, _ value: String) {
            write("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        func file(_ name: String, _ filename: String, _ url: URL) throws {
            let safe = filename.replacingOccurrences(of: "\"", with: "")
            write("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(safe)\"\r\nContent-Type: application/octet-stream\r\n\r\n")
            let r = try FileHandle(forReadingFrom: url)
            defer { try? r.close() }
            while true {
                let chunk = r.readData(ofLength: 4 << 20)
                if chunk.isEmpty { break }
                h.write(chunk)
            }
            write("\r\n")
        }
        let o = r.options
        field("bundleId", r.bundleID)
        field("version", r.version)
        field("title", r.title)
        field("password", r.password)
        if !o.bundleID.isEmpty, o.bundleID != r.bundleID { field("newBundleId", o.bundleID) }
        if !o.name.isEmpty, o.name != r.title { field("newName", o.name) }
        if !o.version.isEmpty, o.version != r.version { field("newVersion", o.version) }
        if !o.minOS.isEmpty { field("minOS", o.minOS) }
        if o.enableDocs { field("enableDocs", "1") }
        if o.rmExtensions { field("rmExtensions", "1") }
        if o.rmWatch { field("rmWatch", "1") }
        if o.rmUISD { field("rmUISD", "1") }
        if o.rmProvision { field("rmProvision", "1") }
        if o.weak { field("weak", "1") }
        try file("p12", "cert.p12", r.p12)
        try file("profile", "profile.mobileprovision", r.profile)
        for u in o.injections { try file("dylib", u.lastPathComponent, u) }
        if let icon = o.icon { try file("icon", "icon.png", icon) }
        switch r.source {
        case .remote(let u): field("ipaUrl", u.absoluteString)
        case .local(let u): try file("ipa", "app.ipa", u)
        }
        write("--\(boundary)--\r\n")
        return out
    }

    static func reason(_ code: String) -> String {
        switch code {
        case "missing_files": return "ملفات الشهادة غير مكتملة."
        case "missing_bundle_id": return "معرّف الحزمة غير متوفر."
        case "bad_ipa_url": return "رابط التطبيق غير مقبول."
        case "ipa_fetch_failed": return "تعذّر تنزيل التطبيق من الرابط."
        case "file_too_large": return "حجم الملف أكبر من المسموح."
        case "not_an_ipa": return "الملف ليس ملف IPA."
        case "sign_failed": return "فشل التوقيع. تحقّق من الشهادة وكلمة المرور."
        case "bad_bundle_id": return "المعرّف الجديد غير صالح (أحرف إنجليزية وأرقام ونقاط فقط)."
        case "bad_name": return "الاسم الجديد طويل أو غير صالح."
        case "bad_version": return "الإصدار الجديد غير صالح."
        case "bad_min_os": return "إصدار iOS الأدنى غير صالح."
        case "bad_deb": return "تعذّر فك ملف deb."
        case "bad_inject_file": return "يجب أن يكون ملف الحقن dylib أو deb."
        default: return "حدث خطأ (\(code))."
        }
    }

    static func request(server: String, path: String, boundary: String) throws -> URLRequest {
        guard let base = URL(string: server), base.scheme == "https" else { throw AppError.message("خدمة التوقيع غير متاحة.") }
        var req = URLRequest(url: base.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.timeoutInterval = 900
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        return req
    }

    /// يقرأ رد السيرفر ويرجّع رابط manifest
    static func parse(_ data: Data, status: Int) -> Result<URL, AppError> {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 200, json?["ok"] as? Bool == true, let s = json?["manifestURL"] as? String, let u = URL(string: s) { return .success(u) }
        if status == 0 || (status >= 500 && json == nil) { return .failure(.message("تعذّر الاتصال بخدمة التوقيع. أعد المحاولة بعد قليل.")) }
        return .failure(.message(reason((json?["reason"] as? String) ?? "http_\(status)")))
    }

    static func installURL(_ manifest: URL) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed; allowed.remove(charactersIn: ":/?&=")
        let enc = manifest.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) ?? manifest.absoluteString
        return URL(string: "itms-services://?action=download-manifest&url=" + enc)
    }
}

/// رد فحص الشهادة من السيرفر
struct CertCheck {
    var status: String   // valid / revoked / unknown / error
    var detail: String
}
