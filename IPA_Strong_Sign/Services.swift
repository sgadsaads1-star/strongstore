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

// MARK: - هل ملف p12 والبروفايل من نفس الشهادة؟

enum CertPairing {
    /// الشهادات اللي البروفايل يسمح بيها (DER)
    static func developerCertificates(_ profile: Data) -> [Data] {
        guard let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let dict = try? PropertyListSerialization.propertyList(from: profile.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any]
        else { return [] }
        return (dict["DeveloperCertificates"] as? [Data]) ?? []
    }

    /// true = متطابقين، false = مو متطابقين، nil = ما نكدر نعرف (iOS ما فهم صيغة p12 — محرك التوقيع يقرر)
    static func matches(p12: Data, password: String, profile: Data) -> Bool? {
        var items: CFArray?
        guard SecPKCS12Import(p12 as CFData, [kSecImportExportPassphrase as String: password] as CFDictionary, &items) == errSecSuccess,
              let first = (items as? [[String: Any]])?.first,
              let idRef = first[kSecImportItemIdentity as String] else { return nil }
        let identity = idRef as! SecIdentity
        var cert: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &cert) == errSecSuccess, let cert else { return nil }
        let der = SecCertificateCopyData(cert) as Data
        let allowed = developerCertificates(profile)
        guard !allowed.isEmpty else { return nil }
        return allowed.contains(der)
    }
}

enum ProvisionParser {
    /// المعرّف اللي يسمح بيه البروفايل كامل: "TEAM.*" (أي تطبيق) أو "TEAM.com.app" (تطبيق واحد)
    static func applicationIdentifier(_ data: Data) -> String? {
        guard let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let dict = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let ent = dict["Entitlements"] as? [String: Any] else { return nil }
        return ent["application-identifier"] as? String
    }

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
    static func check(_ data: Data, password: String, profile: Data) throws {
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, [kSecImportExportPassphrase as String: password] as CFDictionary, &items)
        switch status {
        case errSecSuccess: return
        case errSecAuthFailed: throw AppError.message("كلمة مرور ملف p12 غير صحيحة.")
        default:
            // iOS ما يفهم كل صيغ p12 (مثل ملفات OpenSSL 3 بتشفير AES — رمز -26275).
            // محرك التوقيع يقراها بـ OpenSSL، فنسأله هو: إذا فتحها، الشهادة صالحة للتوقيع.
            if let err = OnDeviceSigner.p12LoadError(p12: data, profile: profile, password: password) {
                throw AppError.message(err)
            }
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

struct SignOptions: Codable, Equatable {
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

    // خيارات إضافية (مثل KSign) — افتراضياتها من الإعدادات ← خيارات التوقيع
    var rmURLSchemes = false   // إزالة URL Schemes
    var forceLocalize = false  // فرض الاسم الجديد على كل اللغات
    var adhoc = false          // توقيع Adhoc (بدون هوية — لـ TrollStore)
    var liquidGlass = 0        // 0 بدون تغيير، 1 تفعيل، 2 تعطيل
    var ppq = false            // حماية PPQ: لاحقة عشوائية للمعرّف
    var proMotion = false      // 120Hz
    var gameMode = false
    var iPadFullScreen = false
    var namePrefix = ""
    var nameSuffix = ""

    var needsServerV2: Bool {
        !name.isEmpty || !version.isEmpty || !bundleID.isEmpty || !minOS.isEmpty || enableDocs || rmExtensions || rmWatch || rmUISD || rmProvision || !injections.isEmpty || icon != nil
    }
}

// MARK: - مصدر ملف التوقيع

enum SignSource {
    case remote(URL)      // ينزّل على الجهاز أولاً
    case local(URL)       // ملف موجود على الجهاز
}

/// رد فحص الشهادة من السيرفر
struct CertCheck {
    var status: String   // valid / revoked / unknown / error
    var detail: String
}
