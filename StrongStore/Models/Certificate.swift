import Foundation

/// One imported signing identity: a .p12 plus the matching .mobileprovision.
/// Files live in Application Support/Certificates/<id>/ with complete file
/// protection; the p12 password lives in the Keychain, never on disk.
struct Certificate: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String            // provisioning profile Name
    var teamName: String
    var teamID: String
    var appIDName: String
    var expiration: Date
    var isEnterprise: Bool       // ProvisionsAllDevices
    var deviceCount: Int
    var addedAt: Date
    var revoked: Bool?           // nil = not checked yet
    var lastChecked: Date?

    var isExpired: Bool { expiration < Date() }
}

/// Fields we read from the CMS-wrapped plist inside a .mobileprovision.
struct ProvisionInfo {
    let name: String
    let teamName: String
    let teamID: String
    let appIDName: String
    let expiration: Date
    let isEnterprise: Bool
    let deviceCount: Int
    let developerCertificates: [Data]

    static func parse(_ data: Data) -> ProvisionInfo? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
        else { return nil }
        let xml = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any],
              let exp = plist["ExpirationDate"] as? Date
        else { return nil }
        return ProvisionInfo(
            name: plist["Name"] as? String ?? "",
            teamName: plist["TeamName"] as? String ?? "",
            teamID: (plist["TeamIdentifier"] as? [String])?.first ?? "",
            appIDName: plist["AppIDName"] as? String ?? "",
            expiration: exp,
            isEnterprise: plist["ProvisionsAllDevices"] as? Bool ?? false,
            deviceCount: (plist["ProvisionedDevices"] as? [String])?.count ?? 0,
            developerCertificates: plist["DeveloperCertificates"] as? [Data] ?? []
        )
    }
}
