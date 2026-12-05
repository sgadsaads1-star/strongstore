import Foundation
import Security
import Zsign
import ZIPFoundation

enum CertificateError: LocalizedError {
    case badProvision, wrongPassword, cannotRead, missingFiles, mismatch, missingP12, missingProvision

    var errorDescription: String? {
        switch self {
        case .badProvision: return "ملف البروفايل (mobileprovision) غير صالح."
        case .wrongPassword: return "كلمة مرور الشهادة غير صحيحة، أو ملف p12 تالف."
        case .cannotRead: return "تعذّر قراءة الملف."
        case .missingFiles: return "ملفات الشهادة ناقصة، احذفها واستوردها من جديد."
        case .mismatch: return "ملف p12 والبروفايل (mobileprovision) مو من نفس الشهادة. اختار الملفين اللي جو ويا بعض."
        case .missingP12: return "بقي اختيار ملف: الشهادة (.p12)"
        case .missingProvision: return "بقي اختيار ملف: البروفايل (.mobileprovision)"
        }
    }
}

@MainActor
final class CertificateStore: ObservableObject {
    @Published private(set) var certificates: [Certificate] = []
    @Published var defaultID: UUID? {
        didSet { UserDefaults.standard.set(defaultID?.uuidString, forKey: "defaultCertificate") }
    }

    private let root: URL
    private var indexURL: URL { root.appendingPathComponent("index.json") }

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = base.appendingPathComponent("Certificates", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.complete])
        var excluded = URLResourceValues(); excluded.isExcludedFromBackup = true
        var r = root; try? r.setResourceValues(excluded)
        load()
        if let s = UserDefaults.standard.string(forKey: "defaultCertificate"), let id = UUID(uuidString: s),
           certificates.contains(where: { $0.id == id }) {
            defaultID = id
        } else {
            defaultID = certificates.first?.id
        }
    }

    var defaultCertificate: Certificate? { certificates.first { $0.id == defaultID } }

    func folder(for c: Certificate) -> URL { root.appendingPathComponent(c.id.uuidString, isDirectory: true) }
    func p12URL(for c: Certificate) -> URL { folder(for: c).appendingPathComponent("cert.p12") }
    func provisionURL(for c: Certificate) -> URL { folder(for: c).appendingPathComponent("profile.mobileprovision") }
    func password(for c: Certificate) -> String { Keychain.get(c.id.uuidString) ?? "" }

    /// Accepts the files the user picked: a .p12 + .mobileprovision, or a .zip
    /// holding them (password from a .txt inside if present).
    func importFiles(_ urls: [URL], password typed: String) async throws -> Certificate {
        var p12: Data?, prov: Data?, zipPassword: String?
        for url in urls {
            switch url.pathExtension.lowercased() {
            case "p12", "pfx": p12 = try readScoped(url)
            case "mobileprovision": prov = try readScoped(url)
            case "zip":
                let found = try Self.unpackZip(url)
                p12 = p12 ?? found.p12; prov = prov ?? found.provision; zipPassword = found.password
            default: break
            }
        }
        guard let p12 else { throw CertificateError.missingP12 }
        guard let prov else { throw CertificateError.missingProvision }
        let password = typed.isEmpty ? (zipPassword ?? "") : typed
        return try await importCertificate(p12: p12, provision: prov, password: password)
    }

    /// Validates the pair before keeping anything: profile parses, password opens
    /// the p12, and the p12's certificate is one the profile was issued for.
    func importCertificate(p12: Data, provision prov: Data, password: String) async throws -> Certificate {
        guard let info = ProvisionInfo.parse(prov) else { throw CertificateError.badProvision }

        switch Self.openWithSecurity(p12: p12, password: password) {
        case .opened(let certDER):
            if !info.developerCertificates.isEmpty, let certDER, !info.developerCertificates.contains(certDER) {
                throw CertificateError.mismatch
            }
        case .wrongPassword:
            throw CertificateError.wrongPassword
        case .unsupported:
            // OpenSSL 3 / AES-256 p12 (SecPKCS12Import -26275): let zsign's OpenSSL decide (spec bug #9).
            guard await Self.opensWithOpenSSL(p12: p12, provision: prov, password: password) else {
                throw CertificateError.wrongPassword
            }
        }

        let cert = Certificate(id: UUID(), name: info.name, teamName: info.teamName, teamID: info.teamID,
                               appIDName: info.appIDName, expiration: info.expiration,
                               isEnterprise: info.isEnterprise, deviceCount: info.deviceCount,
                               addedAt: Date(), revoked: nil, lastChecked: nil)
        let dir = folder(for: cert)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try p12.write(to: p12URL(for: cert), options: [.completeFileProtection, .atomic])
        try prov.write(to: provisionURL(for: cert), options: [.completeFileProtection, .atomic])
        Keychain.set(password, for: cert.id.uuidString)

        certificates.append(cert)
        if defaultID == nil { defaultID = cert.id }
        save()
        return cert
    }

    func delete(_ c: Certificate) {
        try? FileManager.default.removeItem(at: folder(for: c))
        Keychain.delete(c.id.uuidString)
        certificates.removeAll { $0.id == c.id }
        if defaultID == c.id { defaultID = certificates.first?.id }
        save()
    }

    /// Asks Apple's OCSP responder through zsign whether the certificate is revoked.
    func checkRevocation(_ c: Certificate) async {
        let p12 = p12URL(for: c).path, prov = provisionURL(for: c).path, pass = password(for: c)
        let status: Int32 = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                Zsign.checkRevokage(provisionPath: prov, p12Path: p12, p12Password: pass) { status, _, _ in
                    cont.resume(returning: status)
                }
            }
        }
        guard let i = certificates.firstIndex(where: { $0.id == c.id }) else { return }
        // zsign: 0 = valid, 1 = revoked, other = could not check
        certificates[i].revoked = status == 1 ? true : (status == 0 ? false : nil)
        certificates[i].lastChecked = Date()
        save()
    }

    func paths(for c: Certificate) throws -> (p12: String, provision: String, password: String) {
        let p = p12URL(for: c), v = provisionURL(for: c)
        guard FileManager.default.fileExists(atPath: p.path), FileManager.default.fileExists(atPath: v.path)
        else { throw CertificateError.missingFiles }
        return (p.path, v.path, password(for: c))
    }

    // MARK: - Private

    private func readScoped(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: url) else { throw CertificateError.cannotRead }
        return d
    }

    enum P12Result { case opened(Data?), wrongPassword, unsupported }

    /// Security.framework handles legacy (RC2/3DES) p12 files; returns the leaf certificate DER.
    static func openWithSecurity(p12: Data, password: String) -> P12Result {
        var items: CFArray?
        let status = SecPKCS12Import(p12 as CFData, [kSecImportExportPassphrase as String: password] as CFDictionary, &items)
        switch status {
        case errSecSuccess:
            guard let first = (items as? [[String: Any]])?.first,
                  let identityRef = first[kSecImportItemIdentity as String] else { return .opened(nil) }
            let identity = identityRef as! SecIdentity
            var cert: SecCertificate?
            SecIdentityCopyCertificate(identity, &cert)
            return .opened(cert.map { SecCertificateCopyData($0) as Data })
        case errSecAuthFailed:
            return .wrongPassword
        default:
            return .unsupported
        }
    }

    /// zsign/OpenSSL fallback. Its "Unable to initialize certificate" means the password is wrong.
    static func opensWithOpenSSL(p12: Data, provision: Data, password: String) async -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("p12check-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let p = dir.appendingPathComponent("c.p12"), v = dir.appendingPathComponent("p.mobileprovision")
        guard (try? p12.write(to: p)) != nil, (try? provision.write(to: v)) != nil else { return false }
        let message: String? = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                Zsign.checkRevokage(provisionPath: v.path, p12Path: p.path, p12Password: password) { _, _, error in
                    cont.resume(returning: error)
                }
            }
        }
        return !(message ?? "").contains("Unable to initialize certificate")
    }

    struct ZipFound { var p12: Data?; var provision: Data?; var password: String? }

    static func unpackZip(_ url: URL) throws -> ZipFound {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        do { try FileManager.default.unzipItem(at: url, to: dir) } catch { throw CertificateError.cannotRead }
        var found = ZipFound()
        let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for f in files where !f.path.contains("__MACOSX") {
            switch f.pathExtension.lowercased() {
            case "p12", "pfx": found.p12 = found.p12 ?? (try? Data(contentsOf: f))
            case "mobileprovision": found.provision = found.provision ?? (try? Data(contentsOf: f))
            case "txt":
                let name = f.deletingPathExtension().lastPathComponent.lowercased()
                if found.password == nil || name.contains("pass") {
                    let text = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
                    let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                    // "Password: 1234" or just "1234"
                    found.password = line.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces)
                }
            default: break
            }
        }
        return found
    }

    private func load() {
        guard let d = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([Certificate].self, from: d) else { return }
        certificates = list
    }

    private func save() {
        guard let d = try? JSONEncoder().encode(certificates) else { return }
        try? d.write(to: indexURL, options: [.completeFileProtection, .atomic])
    }
}
