import Foundation

/// AltStore / ESign / Feather compatible source (ipastrong.json).
struct Source: Decodable {
    let name: String
    let sourceURL: String?
    let apps: [AppEntry]
}

struct AppEntry: Decodable, Identifiable, Hashable {
    var id: String { bundleIdentifier + "|" + name }
    let name: String
    let bundleIdentifier: String
    let developerName: String?
    let localizedDescription: String?
    let iconURL: String?
    let version: String?
    let downloadURL: String?
    let size: Int?
    let versions: [AppVersion]?

    /// Newest version first; falls back to the top-level fields.
    var latest: AppVersion? {
        if let v = versions?.first { return v }
        guard let url = downloadURL else { return nil }
        return AppVersion(version: version ?? "", downloadURL: url, size: size, sha256: nil, date: nil)
    }
}

struct AppVersion: Decodable, Hashable {
    let version: String
    let downloadURL: String
    let size: Int?
    let sha256: String?
    let date: String?
}
