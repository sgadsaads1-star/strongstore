import Foundation

enum InstallLinkError: Error { case invalidURL }

/// Semi-local OTA: the signed IPA stays on the phone and is served from
/// http://127.0.0.1:8080; only the manifest comes from our own HTTPS endpoint
/// (ipastrong.pages.dev/api/genplist), which accepts loopback URLs only.
struct InstallLinks {
    static let host = "127.0.0.1"
    static let port = 8080
    static let manifestHost = "ipastrong.pages.dev"
    static let manifestPath = "/api/genplist"

    let packageURL: URL
    let manifestURL: URL
    let installURL: URL

    init(sessionID: UUID, bundleID: String, appName: String, bundleVersion: String) throws {
        var payload = URLComponents()
        payload.scheme = "http"
        payload.host = Self.host
        payload.port = Self.port
        payload.path = "/\(sessionID.uuidString.lowercased()).ipa"
        guard let packageURL = payload.url else { throw InstallLinkError.invalidURL }

        var manifest = URLComponents()
        manifest.scheme = "https"
        manifest.host = Self.manifestHost
        manifest.path = Self.manifestPath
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
