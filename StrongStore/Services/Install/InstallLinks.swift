import Foundation

enum InstallLinkError: Error { case invalidURL }

/// Semi-local OTA: the signed IPA stays on the phone and is served from
/// http://127.0.0.1:8080; only the manifest comes from an HTTPS generator.
/// Primary: api.palera.in/genPlist. Fallback: our own ipastrong.pages.dev/api/genplist
/// (same parameters, accepts loopback URLs only).
struct InstallLinks {
    static let host = "127.0.0.1"
    static let port = 8080
    enum Provider: CaseIterable {
        case palera, ipastrong
        var host: String { self == .palera ? "api.palera.in" : "ipastrong.pages.dev" }
        var path: String { self == .palera ? "/genPlist" : "/api/genplist" }
    }

    let packageURL: URL
    let manifestURL: URL
    let installURL: URL

    init(sessionID: UUID, bundleID: String, appName: String, bundleVersion: String, provider: Provider = .palera) throws {
        var payload = URLComponents()
        payload.scheme = "http"
        payload.host = Self.host
        payload.port = Self.port
        payload.path = "/\(sessionID.uuidString.lowercased()).ipa"
        guard let packageURL = payload.url else { throw InstallLinkError.invalidURL }

        var manifest = URLComponents()
        manifest.scheme = "https"
        manifest.host = provider.host
        manifest.path = provider.path
        manifest.queryItems = [
            URLQueryItem(name: "bundleid", value: bundleID),
            URLQueryItem(name: "name", value: appName),
            URLQueryItem(name: "version", value: bundleVersion),
            URLQueryItem(name: "fetchurl", value: packageURL.absoluteString),
        ]
        // A literal "+" would be read as a space by form-style parsers.
        manifest.percentEncodedQuery = manifest.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")

        guard let manifestURL = manifest.url,
              let encoded = manifestURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let installURL = URL(string: "itms-services://?action=download-manifest&url=\(encoded)")
        else { throw InstallLinkError.invalidURL }

        self.packageURL = packageURL
        self.manifestURL = manifestURL
        self.installURL = installURL
    }
}
