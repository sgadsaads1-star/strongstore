import CryptoKit
import Foundation

/// version.json on the server:
/// {
///   "payload": "<base64 of the JSON below>",
///   "signature": "<base64 Ed25519 signature of the payload bytes>"
/// }
/// payload JSON: {"bundleID","version","build","url","size","sha256","notes","minIOS","issued"}
///
/// The app refuses any update whose signature does not verify with
/// Config.updatePublicKey, so a hijacked website alone cannot push a build.
struct UpdateInfo: Decodable, Equatable {
    let bundleID: String
    let version: String
    let build: Int
    let url: String
    let size: Int
    let sha256: String
    let notes: String?
    let minIOS: String?
    let issued: Int
}

enum UpdateError: Error {
    case badSignature, wrongBundle, badPayload, hashMismatch, sizeMismatch, insecureURL
}

struct SignedEnvelope: Decodable {
    let payload: String
    let signature: String
}

enum UpdateVerifier {
    static func verify(envelope data: Data, publicKeyBase64: String) throws -> UpdateInfo {
        let env = try JSONDecoder().decode(SignedEnvelope.self, from: data)
        guard let payload = Data(base64Encoded: env.payload),
              let sig = Data(base64Encoded: env.signature),
              let keyData = Data(base64Encoded: publicKeyBase64) else { throw UpdateError.badPayload }
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: keyData)
        guard key.isValidSignature(sig, for: payload) else { throw UpdateError.badSignature }
        let info = try JSONDecoder().decode(UpdateInfo.self, from: payload)
        guard info.bundleID == Config.expectedBundleID else { throw UpdateError.wrongBundle }
        guard info.url.hasPrefix("https://") else { throw UpdateError.insecureURL }
        return info
    }

    /// Run on the downloaded IPA before signing or installing it.
    static func checkFile(_ fileURL: URL, against info: UpdateInfo) throws {
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        guard data.count == info.size else { throw UpdateError.sizeMismatch }
        let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hex == info.sha256.lowercased() else { throw UpdateError.hashMismatch }
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    @Published private(set) var available: UpdateInfo?

    var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0
    }

    func check() async {
        do {
            var req = URLRequest(url: Config.updateURL)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, _) = try await URLSession.shared.data(for: req)
            let info = try UpdateVerifier.verify(envelope: data, publicKeyBase64: Config.updatePublicKey)
            available = info.build > currentBuild ? info : nil
        } catch {
            available = nil  // fail closed: no prompt on any error
        }
    }
}
