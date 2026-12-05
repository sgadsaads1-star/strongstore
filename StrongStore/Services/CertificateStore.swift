import Foundation
import Security
import Zsign

enum CertificateError: LocalizedError {
    case badProvision, wrongPassword, cannotRead, missingFiles

    var errorDescription: String? {
        switch self {
        case .badProvision: return "ملف البروفايل (mobileprovision) غير صالح."
        case .wrongPassword: return "كلمة مرور الشهادة غير صحيحة، أو ملف p12 تالف."
        case .cannotRead: return "تعذّر قراءة الملف."
        case .missingFiles: return "ملفات الشهادة ناقصة، احذفها واستوردها من جديد."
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

    /// Validates the pair before keeping anything: profile must parse and the
    /// password must open the p12.
    func importCertificate(p12 p12Source: URL, provision provSource: URL, password: String) throws -> Certificate {
        let p12 = try readScoped(p12Source)
        let prov = try readScoped(provSource)
        guard let info = ProvisionInfo.parse(prov) else { throw CertificateError.badProvision }
        guard Self.passwordOpens(p12: p12, password: password) else { throw CertificateError.wrongPassword }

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

    /// Security.framework opens legacy (RC2/3DES) p12 files too.
    static func passwordOpens(p12: Data, password: String) -> Bool {
        var items: CFArray?
        let status = SecPKCS12Import(p12 as CFData, [kSecImportExportPassphrase as String: password] as CFDictionary, &items)
        return status == errSecSuccess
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
